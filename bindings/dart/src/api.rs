//! Internal API consumed by the Dart package through generated FRB bindings.

use flutter_rust_bridge::{DartFnFuture, frb};
use openfood::{
    BarcodeRequest, BatchRequest, CancellationToken, ClientLifecycle, ErrorCode, Food,
    FoodIdentity, Gtin, IdRequest, InvalidRequestReason, Nutrition, NutritionError, OpenFoodClient,
    ProviderRef, ResilienceConfig, SdkError, SearchPage, SearchRequest, Unit, UnitError,
};
use openfood_client_wire::diagnostics::local_diagnostics;
use serde::Serialize;

use crate::{
    configuration::{client_config, provider_config, query_options},
    handle::BridgeValue,
    provider::{DartProvider, provider_capabilities, provider_info},
    ranking::DartRanker,
    wire::{decode, encode, invalid_request, parse_error},
};

#[frb(opaque)]
pub struct BridgeClient {
    inner: BridgeValue<OpenFoodClient>,
    resilience: ResilienceConfig,
}

#[frb(opaque)]
pub struct BridgeSearchPage {
    inner: BridgeValue<SearchPage>,
}

#[frb(opaque)]
pub struct BridgeCancellation {
    pub(crate) token: CancellationToken,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeErrorCode {
    Network,
    Timeout,
    RateLimit,
    Authentication,
    ProviderUnavailable,
    UnsupportedOperation,
    InvalidRequest,
    Parse,
    Cancelled,
    ClientClosed,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BridgeError {
    pub code: BridgeErrorCode,
    pub http_status: Option<u16>,
    pub retry_after_millis: Option<u64>,
    pub invalid_request: Option<String>,
}

pub struct BridgeClientConfig {
    pub defaults_json: Option<String>,
    pub max_concurrent_providers: Option<u32>,
    pub cache_enabled: Option<bool>,
    pub cache_max_entries: Option<u32>,
    pub cache_ttl_millis: Option<u64>,
    pub resilience: Option<BridgeResilienceConfig>,
    pub log_level: Option<BridgeLogLevel>,
}

pub struct BridgeProviderConfig {
    pub enabled: Option<bool>,
    pub priority: Option<i32>,
    pub defaults_json: Option<String>,
    pub cache_ttl_millis: Option<u64>,
    pub resilience: Option<BridgeResilienceConfig>,
    pub max_cache_ttl_millis: Option<u64>,
    pub quota: Option<BridgeRateLimit>,
}

pub struct BridgeResilienceConfig {
    pub timeout_millis: Option<u64>,
    pub max_retries: Option<u32>,
    pub initial_backoff_millis: Option<u64>,
    pub max_backoff_millis: Option<u64>,
    pub failure_threshold: Option<u32>,
    pub cooldown_millis: Option<u64>,
    pub rate_limit: Option<BridgeRateLimit>,
}

pub struct BridgeRateLimit {
    pub max_attempts: u32,
    pub window_millis: u64,
}

pub enum BridgeLogLevel {
    None,
    Error,
    Warning,
    Info,
    Debug,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeLifecycle {
    Created,
    Active,
    Closing,
    Closed,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeProviderStatus {
    Unknown,
    Available,
    Unavailable,
    RateLimited,
}

pub struct BridgeProviderInfo {
    pub id: String,
    pub enabled: bool,
    pub priority: i32,
    pub capabilities_json: String,
    pub status: BridgeProviderStatus,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BridgeProviderOperation {
    Search,
    Barcode,
    Id,
    Batch,
}

pub struct BridgeProviderRequest {
    pub operation: BridgeProviderOperation,
    pub query: Option<String>,
    pub page_size: Option<u32>,
    pub cursor: Option<String>,
    pub barcode: Option<String>,
    pub external_ids: Vec<String>,
    pub filters_json: Option<String>,
    pub options_json: String,
}

/// The Dart callback must catch exceptions and complete with exactly one of these fields.
pub struct BridgeProviderResponse {
    pub payload_json: Option<String>,
    pub error: Option<BridgeError>,
}

pub struct BridgeRankerRequest {
    pub query: String,
    pub candidates_json: String,
}

pub struct BridgeRankerResponse {
    pub scores: Option<Vec<String>>,
    pub error: Option<BridgeError>,
}

pub struct BridgeDataResult {
    pub json: String,
    pub is_partial: bool,
}

impl BridgeDataResult {
    fn new(value: &impl Serialize, is_partial: bool) -> Result<Self, SdkError> {
        Ok(Self {
            json: encode(value)?,
            is_partial,
        })
    }
}

#[frb(non_opaque)]
pub struct BridgePageResult {
    pub page: BridgeSearchPage,
    pub data: BridgeDataResult,
}

fn page_result(page: SearchPage) -> Result<BridgePageResult, SdkError> {
    let data = BridgeDataResult::new(page.result(), page.result().is_partial())?;
    Ok(BridgePageResult {
        page: BridgeSearchPage {
            inner: BridgeValue::new(page)?,
        },
        data,
    })
}

#[frb(sync)]
pub fn bridge_client_create(
    config: Option<BridgeClientConfig>,
) -> Result<BridgeClient, BridgeError> {
    let config = client_config(config)?;
    let resilience = config.resilience;
    let inner = OpenFoodClient::new(config)?;
    Ok(BridgeClient {
        inner: BridgeValue::new(inner)?,
        resilience,
    })
}

pub async fn bridge_client_create_with_ranker(
    config: Option<BridgeClientConfig>,
    callback: impl Fn(BridgeRankerRequest, BridgeCancellation) -> DartFnFuture<BridgeRankerResponse>
    + Send
    + Sync
    + 'static,
) -> Result<BridgeClient, BridgeError> {
    let config = client_config(config)?;
    let resilience = config.resilience;
    let inner = OpenFoodClient::new_with_async_ranker(config, DartRanker::into_ranker(callback))?;
    Ok(BridgeClient {
        inner: BridgeValue::new(inner)?,
        resilience,
    })
}

#[frb(sync)]
pub fn bridge_cancellation_create() -> BridgeCancellation {
    BridgeCancellation {
        token: CancellationToken::new(),
    }
}

#[frb(sync)]
pub fn bridge_cancellation_cancel(cancellation: &BridgeCancellation) {
    cancellation.token.cancel();
}

#[frb(sync)]
pub fn bridge_cancellation_is_cancelled(cancellation: &BridgeCancellation) -> bool {
    cancellation.token.is_cancelled()
}

pub async fn bridge_cancellation_wait(cancellation: &BridgeCancellation) {
    cancellation.token.cancelled().await;
}

pub async fn bridge_client_close(client: &BridgeClient) -> Result<(), BridgeError> {
    client.inner.get()?.close().await;
    Ok(())
}

pub async fn bridge_client_lifecycle(
    client: &BridgeClient,
) -> Result<BridgeLifecycle, BridgeError> {
    Ok(match client.inner.get()?.lifecycle() {
        ClientLifecycle::Created => BridgeLifecycle::Created,
        ClientLifecycle::Active => BridgeLifecycle::Active,
        ClientLifecycle::Closing => BridgeLifecycle::Closing,
        ClientLifecycle::Closed => BridgeLifecycle::Closed,
    })
}

pub async fn bridge_client_register_provider(
    client: &BridgeClient,
    id: String,
    capabilities_json: String,
    config: Option<BridgeProviderConfig>,
    callback: impl Fn(BridgeProviderRequest, BridgeCancellation) -> DartFnFuture<BridgeProviderResponse>
    + Send
    + Sync
    + 'static,
) -> Result<(), BridgeError> {
    let inner = client.inner.get()?;
    let capabilities = provider_capabilities(&capabilities_json)?;
    let (config, limits) = provider_config(config, client.resilience)?;
    inner.register_provider_with_config(
        DartProvider::into_provider(id, capabilities, limits, callback),
        config,
    )?;
    Ok(())
}

pub async fn bridge_client_register_native_provider(
    client: &BridgeClient,
    id: String,
    library_path: String,
    configuration_json: String,
    config: Option<BridgeProviderConfig>,
) -> Result<(), BridgeError> {
    #[cfg(not(target_arch = "wasm32"))]
    {
        register_installed_provider(client, &id, config, || unsafe {
            // SAFETY: the caller selects a trusted library installed with its application.
            openfood_provider_native::load_provider(
                std::path::Path::new(&library_path),
                &id,
                configuration_json.as_bytes(),
            )
        })
    }
    #[cfg(target_arch = "wasm32")]
    {
        let _ = (client, id, library_path, configuration_json, config);
        Err(SdkError::new(ErrorCode::UnsupportedOperation).into())
    }
}

pub async fn bridge_client_register_web_provider(
    client: &BridgeClient,
    id: String,
    configuration_json: String,
    config: Option<BridgeProviderConfig>,
) -> Result<(), BridgeError> {
    #[cfg(target_arch = "wasm32")]
    {
        register_installed_provider(client, &id, config, || {
            crate::web_provider::load_provider(&id, &configuration_json)
        })
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        let _ = (client, id, configuration_json, config);
        Err(SdkError::new(ErrorCode::UnsupportedOperation).into())
    }
}

fn register_installed_provider(
    client: &BridgeClient,
    id: &str,
    config: Option<BridgeProviderConfig>,
    load: impl FnOnce() -> Result<ProviderRef, SdkError>,
) -> Result<(), BridgeError> {
    let resilience = client.resilience;
    let client = client.inner.get()?;
    if matches!(
        client.lifecycle(),
        ClientLifecycle::Closing | ClientLifecycle::Closed
    ) {
        return Err(SdkError::new(ErrorCode::ClientClosed).into());
    }
    FoodIdentity::validate_provider_id(id)
        .map_err(|_| SdkError::invalid_request(InvalidRequestReason::InvalidProviderId))?;
    if client.get_provider(id).is_some() {
        return Err(SdkError::invalid_request(InvalidRequestReason::DuplicateProvider).into());
    }
    let (config, limits) = provider_config(config, resilience)?;
    if limits.max_cache_ttl.is_some() || limits.quota.is_some() {
        return Err(invalid_request(()).into());
    }
    client.register_provider_with_config(load()?, config)?;
    Ok(())
}

pub async fn bridge_client_remove_provider(
    client: &BridgeClient,
    id: String,
) -> Result<(), BridgeError> {
    client.inner.get()?.remove_provider(&id)?;
    Ok(())
}

pub async fn bridge_client_enable_provider(
    client: &BridgeClient,
    id: String,
) -> Result<(), BridgeError> {
    client.inner.get()?.enable_provider(&id)?;
    Ok(())
}

pub async fn bridge_client_disable_provider(
    client: &BridgeClient,
    id: String,
) -> Result<(), BridgeError> {
    client.inner.get()?.disable_provider(&id)?;
    Ok(())
}

pub async fn bridge_client_set_provider_priority(
    client: &BridgeClient,
    id: String,
    priority: i32,
) -> Result<(), BridgeError> {
    client.inner.get()?.set_provider_priority(&id, priority)?;
    Ok(())
}

pub async fn bridge_client_get_provider(
    client: &BridgeClient,
    id: String,
) -> Result<Option<BridgeProviderInfo>, BridgeError> {
    Ok(client
        .inner
        .get()?
        .get_provider(&id)
        .map(provider_info)
        .transpose()?)
}

pub async fn bridge_client_providers(
    client: &BridgeClient,
) -> Result<Vec<BridgeProviderInfo>, BridgeError> {
    Ok(client
        .inner
        .get()?
        .providers()
        .into_iter()
        .map(provider_info)
        .collect::<Result<_, _>>()?)
}

pub async fn bridge_client_clear_cache(client: &BridgeClient) -> Result<(), BridgeError> {
    client.inner.get()?.clear_cache()?;
    Ok(())
}

pub async fn bridge_search(
    client: &BridgeClient,
    query: String,
    options_json: Option<String>,
    cancellation: &BridgeCancellation,
) -> Result<BridgePageResult, BridgeError> {
    let inner = client.inner.get()?;
    let request = SearchRequest {
        query,
        options: query_options(options_json)?,
    };
    let result = local_diagnostics(inner.search(request, &cancellation.token)).await?;
    Ok(page_result(result)?)
}

pub async fn bridge_next_page(
    page: &BridgeSearchPage,
    cancellation: &BridgeCancellation,
) -> Result<Option<BridgePageResult>, BridgeError> {
    let inner = page.inner.get()?;
    let next = local_diagnostics(inner.next_page(&cancellation.token)).await?;
    Ok(next.map(page_result).transpose()?)
}

pub async fn bridge_get_by_barcode(
    client: &BridgeClient,
    barcode: String,
    options_json: Option<String>,
    cancellation: &BridgeCancellation,
) -> Result<BridgeDataResult, BridgeError> {
    let inner = client.inner.get()?;
    let request = BarcodeRequest {
        gtin: Gtin::parse(&barcode).map_err(invalid_request)?,
        options: query_options(options_json)?,
    };
    let result = local_diagnostics(inner.get_by_barcode(request, &cancellation.token)).await?;
    Ok(BridgeDataResult::new(&result, result.is_partial())?)
}

pub async fn bridge_get_by_id(
    client: &BridgeClient,
    provider_id: String,
    external_id: String,
    options_json: Option<String>,
    cancellation: &BridgeCancellation,
) -> Result<BridgeDataResult, BridgeError> {
    let inner = client.inner.get()?;
    let request = IdRequest {
        provider_id,
        external_id,
        options: query_options(options_json)?,
    };
    let result = local_diagnostics(inner.get_by_id(request, &cancellation.token)).await?;
    Ok(BridgeDataResult::new(&result, result.is_partial())?)
}

pub async fn bridge_get_batch(
    client: &BridgeClient,
    provider_id: String,
    external_ids: Vec<String>,
    options_json: Option<String>,
    cancellation: &BridgeCancellation,
) -> Result<BridgeDataResult, BridgeError> {
    let inner = client.inner.get()?;
    let request = BatchRequest {
        provider_id,
        external_ids,
        options: query_options(options_json)?,
    };
    let result = local_diagnostics(inner.get_batch(request, &cancellation.token)).await?;
    Ok(BridgeDataResult::new(&result, result.is_partial())?)
}

#[frb(sync)]
pub fn bridge_food_json(json: String) -> Result<String, BridgeError> {
    let food: Food = serde_json::from_str(&json).map_err(parse_error)?;
    Ok(serde_json::to_string(&food).map_err(parse_error)?)
}

#[frb(sync)]
pub fn bridge_convert_unit(
    amount: f64,
    source: String,
    target: String,
) -> Result<f64, BridgeError> {
    let source = Unit::new(source).map_err(invalid_request)?;
    let target = Unit::new(target).map_err(invalid_request)?;
    Ok(source
        .convert(amount, &target)
        .map_err(|error| match error {
            UnitError::IncompatibleUnits { .. } => SdkError::new(ErrorCode::UnsupportedOperation),
            _ => invalid_request(error),
        })?)
}

#[frb(sync)]
pub fn bridge_calculate_nutrition(
    nutrition_json: String,
    amount: f64,
    unit: String,
) -> Result<String, BridgeError> {
    let nutrition: Nutrition = decode(&nutrition_json)?;
    let unit = Unit::new(unit).map_err(invalid_request)?;
    let set = nutrition
        .calculate(amount, unit)
        .map_err(|error| match error {
            NutritionError::NoCompatibleReference => SdkError::new(ErrorCode::UnsupportedOperation),
            _ => invalid_request(error),
        })?;
    Ok(encode(&set)?)
}
