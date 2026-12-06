//! Native UniFFI scaffold for the Swift and JVM SDKs.

#![cfg(not(target_arch = "wasm32"))]

mod callback;

use std::{path::Path, sync::Arc};

use openfood::{
    BarcodeRequest, BatchRequest, CancellationToken, ClientLifecycle, ErrorCode, Food,
    FoodIdentity, Gtin, IdRequest, InvalidRequestReason, Nutrition, NutritionError, OpenFoodClient,
    ProviderCapabilities, ProviderInfo, ProviderStatus, QueryOptions, ResilienceConfig, SdkError,
    SearchPage, SearchRequest, Unit, UnitError,
};
use openfood_client_wire::callback::{ForeignProvider, ForeignRanker};
use openfood_client_wire::{client_config, diagnostics::local_diagnostics, provider_config};
use serde::Serialize;
use serde_json::{Value, json};

use callback::{HostCallback, UniffiCallback};

uniffi::setup_scaffolding!();

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum BridgeError {
    #[error("OpenFood operation failed")]
    Failure { payload: String },
}

impl From<SdkError> for BridgeError {
    fn from(error: SdkError) -> Self {
        let payload =
            serde_json::to_string(&error).unwrap_or_else(|_| String::from(r#"{"code":"parse"}"#));
        Self::Failure { payload }
    }
}

impl From<uniffi::UnexpectedUniFFICallbackError> for BridgeError {
    fn from(_: uniffi::UnexpectedUniFFICallbackError) -> Self {
        SdkError::new(ErrorCode::Parse).into()
    }
}

#[derive(Default, uniffi::Object)]
pub struct Cancellation(CancellationToken);

#[uniffi::export]
impl Cancellation {
    #[uniffi::constructor]
    pub fn new() -> Arc<Self> {
        Arc::new(Self::default())
    }

    pub fn cancel(&self) {
        self.0.cancel();
    }

    pub fn is_cancelled(&self) -> bool {
        self.0.is_cancelled()
    }

    pub async fn when_cancelled(&self) {
        self.0.cancelled().await;
    }
}

fn token(cancellation: Option<Arc<Cancellation>>) -> CancellationToken {
    cancellation.map_or_else(CancellationToken::new, |value| value.0.child_token())
}

#[derive(uniffi::Object)]
pub struct BridgePage(SearchPage);

#[uniffi::export(async_runtime = "tokio")]
impl BridgePage {
    pub fn result_json(&self) -> Result<String, BridgeError> {
        let data = self.0.result();
        output(&PartialResult {
            data,
            is_partial: data.is_partial(),
        })
    }

    pub async fn next_page(
        &self,
        cancellation: Option<Arc<Cancellation>>,
    ) -> Result<Option<Arc<Self>>, BridgeError> {
        let token = token(cancellation);
        let _cancel_on_drop = token.clone().drop_guard();
        let result = local_diagnostics(self.0.next_page(&token)).await?;
        Ok(result.map(|page| Arc::new(Self(page))))
    }
}

#[derive(uniffi::Object)]
pub struct BridgeClient {
    client: OpenFoodClient,
    resilience: ResilienceConfig,
}

impl BridgeClient {
    fn validate_registration(&self, id: &str) -> Result<(), BridgeError> {
        if matches!(
            self.client.lifecycle(),
            ClientLifecycle::Closing | ClientLifecycle::Closed
        ) {
            return Err(SdkError::new(ErrorCode::ClientClosed).into());
        }
        FoodIdentity::validate_provider_id(id)
            .map_err(|_| SdkError::invalid_request(InvalidRequestReason::InvalidProviderId))?;
        if self.client.get_provider(id).is_some() {
            return Err(SdkError::invalid_request(InvalidRequestReason::DuplicateProvider).into());
        }
        Ok(())
    }
}

#[uniffi::export(async_runtime = "tokio")]
impl BridgeClient {
    #[uniffi::constructor]
    pub fn new(
        configuration: Option<String>,
        ranker: Option<Arc<dyn HostCallback>>,
    ) -> Result<Arc<Self>, BridgeError> {
        let config = client_config(configuration.as_deref())?;
        let resilience = config.resilience;
        let client = match ranker {
            Some(ranker) => OpenFoodClient::new_with_async_ranker(
                config,
                Arc::new(ForeignRanker(Arc::new(UniffiCallback(ranker)))),
            )?,
            None => OpenFoodClient::new(config)?,
        };
        Ok(Arc::new(Self { client, resilience }))
    }

    pub fn lifecycle(&self) -> String {
        match self.client.lifecycle() {
            ClientLifecycle::Created => "created",
            ClientLifecycle::Active => "active",
            ClientLifecycle::Closing => "closing",
            ClientLifecycle::Closed => "closed",
        }
        .to_owned()
    }

    pub async fn shutdown(&self) {
        self.client.close().await;
    }

    pub fn register_native(
        &self,
        id: String,
        path: String,
        configuration: String,
        policy: Option<String>,
    ) -> Result<(), BridgeError> {
        self.validate_registration(&id)?;
        let (config, limits) = provider_config(policy.as_deref(), self.resilience)?;
        if limits.max_cache_ttl.is_some() || limits.quota.is_some() {
            return Err(invalid_input(()));
        }
        // SAFETY: the application supplies an explicitly trusted installed provider library.
        let provider = unsafe {
            openfood_provider_native::load_provider(
                Path::new(&path),
                &id,
                configuration.as_bytes(),
            )?
        };
        self.client
            .register_provider_with_config(provider, config)?;
        Ok(())
    }

    pub fn register_host(
        &self,
        id: String,
        capabilities: String,
        callback: Arc<dyn HostCallback>,
        policy: Option<String>,
    ) -> Result<(), BridgeError> {
        self.validate_registration(&id)?;
        let capabilities: ProviderCapabilities =
            serde_json::from_str(&capabilities).map_err(invalid_input)?;
        let (config, limits) = provider_config(policy.as_deref(), self.resilience)?;
        self.client.register_provider_with_config(
            Arc::new(ForeignProvider {
                id,
                capabilities,
                limits,
                callback: Arc::new(UniffiCallback(callback)),
            }),
            config,
        )?;
        Ok(())
    }

    pub fn remove_provider(&self, id: String) -> Result<(), BridgeError> {
        self.client.remove_provider(&id)?;
        Ok(())
    }

    pub fn enable_provider(&self, id: String) -> Result<(), BridgeError> {
        self.client.enable_provider(&id).map_err(Into::into)
    }

    pub fn disable_provider(&self, id: String) -> Result<(), BridgeError> {
        self.client.disable_provider(&id).map_err(Into::into)
    }

    pub fn set_provider_priority(&self, id: String, priority: i32) -> Result<(), BridgeError> {
        self.client
            .set_provider_priority(&id, priority)
            .map_err(Into::into)
    }

    pub fn providers_json(&self) -> Result<String, BridgeError> {
        output(
            &self
                .client
                .providers()
                .into_iter()
                .map(provider_info)
                .collect::<Vec<_>>(),
        )
    }

    pub fn get_provider_json(&self, id: String) -> Result<Option<String>, BridgeError> {
        self.client
            .get_provider(&id)
            .map(|info| output(&provider_info(info)))
            .transpose()
    }

    pub fn clear_cache(&self) -> Result<(), BridgeError> {
        self.client.clear_cache().map_err(Into::into)
    }

    pub async fn search(
        &self,
        query: String,
        query_options: Option<String>,
        cancellation: Option<Arc<Cancellation>>,
    ) -> Result<Arc<BridgePage>, BridgeError> {
        let request = SearchRequest {
            query,
            options: options(query_options.as_deref())?,
        };
        let token = token(cancellation);
        let _cancel_on_drop = token.clone().drop_guard();
        let page = local_diagnostics(self.client.search(request, &token)).await?;
        Ok(Arc::new(BridgePage(page)))
    }

    pub async fn get_by_barcode(
        &self,
        barcode: String,
        query_options: Option<String>,
        cancellation: Option<Arc<Cancellation>>,
    ) -> Result<String, BridgeError> {
        let request = BarcodeRequest {
            gtin: Gtin::parse(&barcode).map_err(invalid_input)?,
            options: options(query_options.as_deref())?,
        };
        let token = token(cancellation);
        let _cancel_on_drop = token.clone().drop_guard();
        let data = local_diagnostics(self.client.get_by_barcode(request, &token)).await?;
        output(&PartialResult {
            data: &data,
            is_partial: data.is_partial(),
        })
    }

    pub async fn get_by_id(
        &self,
        provider_id: String,
        external_id: String,
        query_options: Option<String>,
        cancellation: Option<Arc<Cancellation>>,
    ) -> Result<String, BridgeError> {
        let request = IdRequest {
            provider_id,
            external_id,
            options: options(query_options.as_deref())?,
        };
        let token = token(cancellation);
        let _cancel_on_drop = token.clone().drop_guard();
        let data = local_diagnostics(self.client.get_by_id(request, &token)).await?;
        output(&PartialResult {
            data: &data,
            is_partial: data.is_partial(),
        })
    }

    pub async fn get_batch(
        &self,
        provider_id: String,
        external_ids: Vec<String>,
        query_options: Option<String>,
        cancellation: Option<Arc<Cancellation>>,
    ) -> Result<String, BridgeError> {
        let request = BatchRequest {
            provider_id,
            external_ids,
            options: options(query_options.as_deref())?,
        };
        let token = token(cancellation);
        let _cancel_on_drop = token.clone().drop_guard();
        let data = local_diagnostics(self.client.get_batch(request, &token)).await?;
        output(&PartialResult {
            data: &data,
            is_partial: data.is_partial(),
        })
    }
}

#[uniffi::export]
pub fn normalize_food_json(food: String) -> Result<String, BridgeError> {
    let food: Food = serde_json::from_str(&food).map_err(invalid_input)?;
    output(&food)
}

#[uniffi::export]
pub fn convert_unit(amount: f64, source: String, target: String) -> Result<f64, BridgeError> {
    let source = Unit::new(source).map_err(invalid_input)?;
    let target = Unit::new(target).map_err(invalid_input)?;
    source
        .convert(amount, &target)
        .map_err(|failure| match failure {
            UnitError::IncompatibleUnits { .. } => {
                SdkError::new(ErrorCode::UnsupportedOperation).into()
            }
            _ => invalid_input(failure),
        })
}

#[uniffi::export]
pub fn calculate_nutrition(
    nutrition: String,
    amount: f64,
    unit: String,
) -> Result<String, BridgeError> {
    let nutrition: Nutrition = serde_json::from_str(&nutrition).map_err(invalid_input)?;
    let unit = Unit::new(unit).map_err(invalid_input)?;
    let data = nutrition
        .calculate(amount, unit)
        .map_err(|failure| match failure {
            NutritionError::NoCompatibleReference => {
                SdkError::new(ErrorCode::UnsupportedOperation).into()
            }
            _ => invalid_input(failure),
        })?;
    output(&data)
}

#[derive(Serialize)]
struct PartialResult<'a, T> {
    #[serde(flatten)]
    data: &'a T,
    is_partial: bool,
}

fn output(value: &impl Serialize) -> Result<String, BridgeError> {
    serde_json::to_string(value).map_err(|_| SdkError::new(ErrorCode::Parse).into())
}

fn invalid_input(_: impl Sized) -> BridgeError {
    SdkError::new(ErrorCode::InvalidRequest).into()
}

fn options(text: Option<&str>) -> Result<QueryOptions, BridgeError> {
    text.map_or_else(
        || Ok(QueryOptions::default()),
        |text| serde_json::from_str(text).map_err(invalid_input),
    )
}

fn provider_info(info: ProviderInfo) -> Value {
    let status = match info.status {
        ProviderStatus::Unknown => "unknown",
        ProviderStatus::Available => "available",
        ProviderStatus::Unavailable => "unavailable",
        ProviderStatus::RateLimited => "rate_limited",
    };
    json!({"id": info.id, "enabled": info.enabled, "priority": info.priority,
        "capabilities": info.capabilities, "status": status})
}
