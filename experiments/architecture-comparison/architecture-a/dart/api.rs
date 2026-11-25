use std::sync::Arc;
use std::time::Duration;

use async_trait::async_trait;
use flutter_rust_bridge::DartFnFuture;
use openfood_comparison_core::{
    normalize_gtin as normalize_core_gtin, parse_custom_json, Cancellation as CoreCancellation,
    process_documents as process_core_documents, Client as CoreClient, Food, FoodProvider,
    ProviderFailure,
};

type ProviderCallback =
    dyn Fn(String, DartCancellationToken) -> DartFnFuture<String> + Send + Sync + 'static;

struct DartProvider {
    id: String,
    callback: Box<ProviderCallback>,
}

#[async_trait]
impl FoodProvider for DartProvider {
    async fn search(
        &self,
        query: &str,
        cancellation: CoreCancellation,
        _operation_id: u64,
    ) -> Result<Vec<Food>, ProviderFailure> {
        let callback = (self.callback)(
            query.to_owned(),
            DartCancellationToken {
                inner: cancellation.clone(),
            },
        );
        tokio::pin!(callback);
        let response = tokio::select! {
            value = &mut callback => value,
            _ = cancellation.cancelled() => {
                // Drain cooperative Dart callbacks before returning across the
                // bridge so their eventual reply does not target a closed call.
                let _ = tokio::time::timeout(Duration::from_millis(450), &mut callback).await;
                return Err(ProviderFailure::new("cancelled", "provider operation was cancelled"));
            }
        };
        parse_custom_json(&response, &self.id)
    }
}

pub struct DartClient {
    inner: Arc<CoreClient>,
}

pub struct DartCancellationToken {
    inner: CoreCancellation,
}

#[flutter_rust_bridge::frb(sync)]
pub fn client_new(
    base_url: String,
    timeout_ms: u64,
    cache_ttl_ms: u64,
    cache_capacity: usize,
) -> Result<DartClient, String> {
    let inner = CoreClient::new(&base_url, timeout_ms, cache_ttl_ms, cache_capacity)
        .map_err(|error| format!("{}: {}", error.code, error.message))?;
    Ok(DartClient { inner })
}

pub async fn client_register(
    client: &DartClient,
    id: String,
    callback: impl Fn(String, DartCancellationToken) -> DartFnFuture<String> + Send + Sync + 'static,
) -> Result<bool, String> {
    let provider = DartProvider {
        id: id.clone(),
        callback: Box::new(callback),
    };
    client
        .inner
        .register(id, Arc::new(provider))
        .map_err(|error| format!("{}: {}", error.code, error.message))
}

#[flutter_rust_bridge::frb(sync)]
pub fn client_remove(client: &DartClient, id: String) -> bool {
    client.inner.remove(&id).unwrap_or(false)
}

#[flutter_rust_bridge::frb(sync)]
pub fn client_clear_cache(client: &DartClient) -> Result<(), String> {
    client
        .inner
        .clear_cache()
        .map_err(|error| format!("{}: {}", error.code, error.message))
}

pub async fn client_search(
    client: &DartClient,
    query: String,
    provider_ids: Option<Vec<String>>,
    use_cache: bool,
    timeout_ms: u64,
    cancellation: &DartCancellationToken,
) -> Result<String, String> {
    let result = client
        .inner
        .search_cancellable(
            query,
            provider_ids,
            use_cache,
            timeout_ms,
            cancellation.inner.clone(),
            Default::default(),
        )
        .await
        .map_err(|error| format!("{}: {}", error.code, error.message))?;
    serde_json::to_string(&result).map_err(|error| error.to_string())
}

#[flutter_rust_bridge::frb(sync)]
pub fn cancellation_new() -> DartCancellationToken {
    DartCancellationToken {
        inner: CoreCancellation::new(),
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn cancellation_cancel(token: &DartCancellationToken) {
    token.inner.cancel();
}

#[flutter_rust_bridge::frb(sync)]
pub fn cancellation_is_cancelled(token: &DartCancellationToken) -> bool {
    token.inner.is_cancelled()
}

pub async fn cancellation_wait(token: &DartCancellationToken) {
    token.inner.cancelled().await;
}

#[flutter_rust_bridge::frb(sync)]
pub fn normalize_gtin(value: String) -> Option<String> {
    normalize_core_gtin(&value)
}

#[flutter_rust_bridge::frb(sync)]
pub fn process_documents(off_json: String, usda_json: String) -> Result<String, String> {
    let groups = process_core_documents(&off_json, &usda_json)
        .map_err(|error| format!("{}: {}", error.code, error.message))?;
    serde_json::to_string(&groups).map_err(|error| error.to_string())
}
