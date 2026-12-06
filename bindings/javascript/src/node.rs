mod callback;
mod provider;
mod ranking;

use std::{path::Path, sync::Arc};

use napi::{Error, Result, Status};
use napi_derive::napi;
use openfood::{
    BarcodeRequest, BatchRequest, CancellationToken, ClientLifecycle, ErrorCode, Food,
    FoodIdentity, Gtin, IdRequest, InvalidRequestReason, Nutrition, NutritionError, OpenFoodClient,
    ProviderCapabilities, ProviderInfo, ProviderStatus, QueryOptions, ResilienceConfig, SdkError,
    SearchPage, SearchRequest, Unit, UnitError,
};
use openfood_client_wire::{client_config, diagnostics::local_diagnostics, provider_config};
use openfood_provider_wire::javascript::{decode, encode};
use serde::Serialize;
use serde_json::{Value, json};

use callback::JsCallback;

#[napi(js_name = "Cancellation")]
pub struct NativeCancellation(CancellationToken);

#[napi]
impl NativeCancellation {
    #[napi(constructor)]
    pub fn new() -> Self {
        Self(CancellationToken::new())
    }

    #[napi]
    pub fn cancel(&self) {
        self.0.cancel();
    }

    #[napi(getter)]
    pub fn cancelled(&self) -> bool {
        self.0.is_cancelled()
    }

    #[napi]
    pub async fn when_cancelled(&self) -> Result<()> {
        self.0.cancelled().await;
        Ok(())
    }
}

fn operation_token(cancellation: Option<&NativeCancellation>) -> CancellationToken {
    cancellation.map_or_else(CancellationToken::new, |token| token.0.child_token())
}

#[napi(js_name = "SearchPage")]
pub struct NativeSearchPage(SearchPage);

#[napi]
impl NativeSearchPage {
    #[napi(getter)]
    pub fn result_json(&self) -> Result<String> {
        let result = self.0.result();
        output(&PartialResult::new(result, result.is_partial()))
    }

    #[napi]
    pub async fn next_page(
        &self,
        cancellation: Option<&NativeCancellation>,
    ) -> Result<Option<NativeSearchPage>> {
        let token = operation_token(cancellation);
        let _cancel_on_drop = token.clone().drop_guard();
        local_diagnostics(self.0.next_page(&token))
            .await
            .map(|page| page.map(NativeSearchPage))
            .map_err(error)
    }
}

#[napi(js_name = "Client")]
pub struct NativeClient {
    client: OpenFoodClient,
    resilience: ResilienceConfig,
}

#[napi]
impl NativeClient {
    #[napi(constructor)]
    pub fn new(configuration: Option<String>, ranker: Option<JsCallback<'_>>) -> Result<Self> {
        let config = client_config(configuration.as_deref()).map_err(error)?;
        let resilience = config.resilience;
        match ranker {
            Some(ranker) => OpenFoodClient::new_with_async_ranker(
                config,
                Arc::new(ranking::NodeRanker(callback::new(ranker)?)),
            ),
            None => OpenFoodClient::new(config),
        }
        .map(|client| Self { client, resilience })
        .map_err(error)
    }

    #[napi(getter)]
    pub fn lifecycle(&self) -> String {
        match self.client.lifecycle() {
            ClientLifecycle::Created => "created",
            ClientLifecycle::Active => "active",
            ClientLifecycle::Closing => "closing",
            ClientLifecycle::Closed => "closed",
        }
        .to_owned()
    }

    #[napi]
    pub async fn close(&self) -> Result<()> {
        self.client.close().await;
        Ok(())
    }

    #[napi]
    pub fn register_native(
        &self,
        id: String,
        path: String,
        configuration: String,
        policy: Option<String>,
    ) -> Result<()> {
        validate_registration(&self.client, &id)?;
        let (config, limits) =
            provider_config(policy.as_deref(), self.resilience).map_err(error)?;
        if limits.max_cache_ttl.is_some() || limits.quota.is_some() {
            return Err(invalid_input(()));
        }
        // SAFETY: the application chooses an installed, trusted provider library.
        let provider = unsafe {
            openfood_provider_native::load_provider(Path::new(&path), &id, configuration.as_bytes())
        }
        .map_err(error)?;
        self.client
            .register_provider_with_config(provider, config)
            .map_err(error)
    }

    #[napi]
    pub fn register_host(
        &self,
        id: String,
        capabilities: String,
        function: JsCallback<'_>,
        policy: Option<String>,
    ) -> Result<()> {
        validate_registration(&self.client, &id)?;
        let capabilities: ProviderCapabilities = decode(&capabilities).map_err(invalid_input)?;
        let (config, limits) =
            provider_config(policy.as_deref(), self.resilience).map_err(error)?;
        let callback = callback::new(function)?;
        self.client
            .register_provider_with_config(
                Arc::new(provider::NodeProvider {
                    id,
                    capabilities,
                    limits,
                    callback,
                }),
                config,
            )
            .map_err(error)
    }

    #[napi]
    pub fn remove_provider(&self, id: String) -> Result<()> {
        self.client.remove_provider(&id).map(drop).map_err(error)
    }

    #[napi]
    pub fn enable_provider(&self, id: String) -> Result<()> {
        self.client.enable_provider(&id).map_err(error)
    }

    #[napi]
    pub fn disable_provider(&self, id: String) -> Result<()> {
        self.client.disable_provider(&id).map_err(error)
    }

    #[napi]
    pub fn set_provider_priority(&self, id: String, priority: f64) -> Result<()> {
        if priority.fract() != 0.0
            || !(f64::from(i32::MIN)..=f64::from(i32::MAX)).contains(&priority)
        {
            return Err(invalid_input(()));
        }
        self.client
            .set_provider_priority(&id, priority as i32)
            .map_err(error)
    }

    #[napi]
    pub fn providers_json(&self) -> Result<String> {
        output(
            &self
                .client
                .providers()
                .into_iter()
                .map(provider_info)
                .collect::<Vec<_>>(),
        )
    }

    #[napi]
    pub fn get_provider_json(&self, id: String) -> Result<Option<String>> {
        self.client
            .get_provider(&id)
            .map(|info| output(&provider_info(info)))
            .transpose()
    }

    #[napi]
    pub fn clear_cache(&self) -> Result<()> {
        self.client.clear_cache().map_err(error)
    }

    #[napi]
    pub async fn search(
        &self,
        query: String,
        query_options: Option<String>,
        cancellation: Option<&NativeCancellation>,
    ) -> Result<NativeSearchPage> {
        let request = SearchRequest {
            query,
            options: options(query_options.as_deref())?,
        };
        let token = operation_token(cancellation);
        let _cancel_on_drop = token.clone().drop_guard();
        local_diagnostics(self.client.search(request, &token))
            .await
            .map(NativeSearchPage)
            .map_err(error)
    }

    #[napi]
    pub async fn get_by_barcode(
        &self,
        barcode: String,
        query_options: Option<String>,
        cancellation: Option<&NativeCancellation>,
    ) -> Result<String> {
        let request = BarcodeRequest {
            gtin: Gtin::parse(&barcode).map_err(invalid_input)?,
            options: options(query_options.as_deref())?,
        };
        let token = operation_token(cancellation);
        let _cancel_on_drop = token.clone().drop_guard();
        let result = local_diagnostics(self.client.get_by_barcode(request, &token))
            .await
            .map_err(error)?;
        output(&PartialResult::new(&result, result.is_partial()))
    }

    #[napi]
    pub async fn get_by_id(
        &self,
        provider_id: String,
        external_id: String,
        query_options: Option<String>,
        cancellation: Option<&NativeCancellation>,
    ) -> Result<String> {
        let request = IdRequest {
            provider_id,
            external_id,
            options: options(query_options.as_deref())?,
        };
        let token = operation_token(cancellation);
        let _cancel_on_drop = token.clone().drop_guard();
        let result = local_diagnostics(self.client.get_by_id(request, &token))
            .await
            .map_err(error)?;
        output(&PartialResult::new(&result, result.is_partial()))
    }

    #[napi]
    pub async fn get_batch(
        &self,
        provider_id: String,
        external_ids: Vec<String>,
        query_options: Option<String>,
        cancellation: Option<&NativeCancellation>,
    ) -> Result<String> {
        let request = BatchRequest {
            provider_id,
            external_ids,
            options: options(query_options.as_deref())?,
        };
        let token = operation_token(cancellation);
        let _cancel_on_drop = token.clone().drop_guard();
        let result = local_diagnostics(self.client.get_batch(request, &token))
            .await
            .map_err(error)?;
        output(&PartialResult::new(&result, result.is_partial()))
    }
}

#[napi]
pub fn normalize_food_json(food: String) -> Result<String> {
    let food: Food = decode(&food).map_err(invalid_input)?;
    output(&food)
}

#[napi]
pub fn convert_unit(amount: f64, source: String, target: String) -> Result<f64> {
    let source = Unit::new(source).map_err(invalid_input)?;
    let target = Unit::new(target).map_err(invalid_input)?;
    source
        .convert(amount, &target)
        .map_err(|failure| match failure {
            UnitError::IncompatibleUnits { .. } => {
                error(SdkError::new(ErrorCode::UnsupportedOperation))
            }
            _ => invalid_input(failure),
        })
}

#[napi]
pub fn calculate_nutrition(nutrition: String, amount: f64, unit: String) -> Result<String> {
    let nutrition: Nutrition = decode(&nutrition).map_err(invalid_input)?;
    let unit = Unit::new(unit).map_err(invalid_input)?;
    let result = nutrition
        .calculate(amount, unit)
        .map_err(|failure| match failure {
            NutritionError::NoCompatibleReference => {
                error(SdkError::new(ErrorCode::UnsupportedOperation))
            }
            _ => invalid_input(failure),
        })?;
    output(&result)
}

fn error(failure: SdkError) -> Error {
    let reason = encode(&failure).unwrap_or_else(|_| String::from(r#"{"code":"parse"}"#));
    Error::new(Status::GenericFailure, reason)
}

fn invalid_input(_: impl Sized) -> Error {
    error(SdkError::new(ErrorCode::InvalidRequest))
}

fn output(value: &impl Serialize) -> Result<String> {
    encode(value).map_err(|_| error(SdkError::new(ErrorCode::Parse)))
}

#[derive(Serialize)]
struct PartialResult<'a, T> {
    #[serde(flatten)]
    result: &'a T,
    is_partial: bool,
}

impl<'a, T> PartialResult<'a, T> {
    fn new(result: &'a T, is_partial: bool) -> Self {
        Self { result, is_partial }
    }
}

fn options(text: Option<&str>) -> Result<QueryOptions> {
    text.map_or_else(
        || Ok(QueryOptions::default()),
        |text| decode(text).map_err(invalid_input),
    )
}

fn validate_registration(client: &OpenFoodClient, id: &str) -> Result<()> {
    if matches!(
        client.lifecycle(),
        ClientLifecycle::Closing | ClientLifecycle::Closed
    ) {
        return Err(error(SdkError::new(ErrorCode::ClientClosed)));
    }
    FoodIdentity::validate_provider_id(id).map_err(|_| {
        error(SdkError::invalid_request(
            InvalidRequestReason::InvalidProviderId,
        ))
    })?;
    if client.get_provider(id).is_some() {
        return Err(error(SdkError::invalid_request(
            InvalidRequestReason::DuplicateProvider,
        )));
    }
    Ok(())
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
