use std::{collections::HashMap, sync::Arc};

use async_trait::async_trait;
use napi::{
    Env, JsFunction, Result, Status,
    bindgen_prelude::Promise,
    threadsafe_function::{
        ErrorStrategy, ThreadSafeCallContext, ThreadsafeFunction, ThreadsafeFunctionCallMode,
    },
};
use napi_derive::napi;
use openfood_comparison_core::{
    Cancellation as CoreCancellation, Client as CoreClient, Food, FoodProvider, ProviderFailure,
    process_documents as process_core_documents,
};
use serde_json::Value;

type ProviderCallback = ThreadsafeFunction<(String, u32, bool), ErrorStrategy::CalleeHandled>;

struct JsProvider {
    id: String,
    callback: ProviderCallback,
}

struct JsCallGuard {
    callback: ProviderCallback,
    operation_id: u32,
    complete: bool,
}

impl Drop for JsCallGuard {
    fn drop(&mut self) {
        if !self.complete {
            let _ = self.callback.call(
                Ok((String::new(), self.operation_id, true)),
                ThreadsafeFunctionCallMode::NonBlocking,
            );
        }
    }
}

impl JsCallGuard {
    async fn cancel_and_wait(&mut self) {
        if self.complete {
            return;
        }
        if let Ok(promise) = self
            .callback
            .call_async::<Promise<String>>(Ok((String::new(), self.operation_id, true)))
            .await
        {
            let _ = tokio::time::timeout(std::time::Duration::from_millis(250), promise).await;
        }
        self.complete = true;
    }
}

fn provider_error(error: impl ToString) -> ProviderFailure {
    ProviderFailure::new("provider", error.to_string())
}

#[async_trait]
impl FoodProvider for JsProvider {
    async fn search(
        &self,
        query: &str,
        cancellation: CoreCancellation,
        operation_id: u64,
    ) -> std::result::Result<Vec<Food>, ProviderFailure> {
        let operation_id = operation_id as u32;
        let mut guard = JsCallGuard {
            callback: self.callback.clone(),
            operation_id,
            complete: false,
        };
        let call = self.callback.call_async::<Promise<String>>(Ok((
            query.to_owned(),
            operation_id,
            false,
        )));
        let promise = tokio::select! {
            result = call => result.map_err(provider_error)?,
            _ = cancellation.cancelled() => {
                guard.cancel_and_wait().await;
                return Err(ProviderFailure::new("cancelled", "custom provider operation was cancelled"));
            },
        };
        tokio::pin!(promise);
        let json = tokio::select! {
            result = &mut promise => result.map_err(provider_error)?,
            _ = cancellation.cancelled() => {
                guard.cancel_and_wait().await;
                let _ = tokio::time::timeout(std::time::Duration::from_millis(250), &mut promise).await;
                return Err(ProviderFailure::new("cancelled", "custom provider operation was cancelled"));
            },
        };
        guard.complete = true;
        let envelope: Value = serde_json::from_str(&json)
            .map_err(|_| ProviderFailure::new("parse", "custom provider returned invalid JSON"))?;
        if let Some(message) = envelope.get("error").and_then(Value::as_str) {
            return Err(ProviderFailure::new("provider", message));
        }
        let foods = envelope
            .get("foods")
            .cloned()
            .ok_or_else(|| ProviderFailure::new("parse", "custom provider result omitted foods"))?;
        let foods: Vec<Food> = serde_json::from_value(foods)
            .map_err(|error| ProviderFailure::new("parse", error.to_string()))?;
        if foods.iter().any(|food| food.provider_id != self.id) {
            return Err(ProviderFailure::new(
                "provider",
                "custom provider returned a mismatched provider id",
            ));
        }
        Ok(foods)
    }
}

#[napi]
pub struct Cancellation {
    inner: CoreCancellation,
}

#[napi]
impl Cancellation {
    #[napi(constructor)]
    pub fn new() -> Self {
        Self {
            inner: CoreCancellation::new(),
        }
    }

    #[napi]
    pub fn cancel(&self) {
        self.inner.cancel();
    }
}

#[napi]
pub struct Client {
    core: Arc<CoreClient>,
}

#[napi]
impl Client {
    #[napi(constructor)]
    pub fn new(
        base_url: String,
        timeout_ms: Option<u32>,
        cache_ttl_ms: Option<u32>,
        cache_capacity: Option<u32>,
    ) -> Result<Self> {
        let core = CoreClient::new(
            &base_url,
            timeout_ms.unwrap_or(1000) as u64,
            cache_ttl_ms.unwrap_or(1000) as u64,
            cache_capacity.unwrap_or(128) as usize,
        )
        .map_err(|error| napi::Error::new(Status::InvalidArg, error.message))?;
        Ok(Self { core })
    }

    #[napi]
    pub fn register(&self, id: String, callback: JsFunction, env: Env) -> Result<bool> {
        let mut provider: ProviderCallback = callback.create_threadsafe_function(
            0,
            |context: ThreadSafeCallContext<(String, u32, bool)>| {
                let (query, operation_id, cancelled) = context.value;
                Ok(vec![
                    context
                        .env
                        .create_string(if cancelled { "cancel" } else { "search" })?
                        .into_unknown(),
                    context.env.create_uint32(operation_id)?.into_unknown(),
                    context.env.create_string(&query)?.into_unknown(),
                ])
            },
        )?;
        provider.unref(&env)?;
        let registered = self
            .core
            .register(
                id.clone(),
                Arc::new(JsProvider {
                    id,
                    callback: provider,
                }),
            )
            .map_err(|error| napi::Error::new(Status::InvalidArg, error.message))?;
        Ok(registered)
    }

    #[napi]
    pub fn remove(&self, id: String) -> bool {
        self.core.remove(&id).unwrap_or(false)
    }

    #[napi]
    pub fn clear_cache(&self) -> Result<()> {
        self.core
            .clear_cache()
            .map_err(|error| napi::Error::new(Status::GenericFailure, error.message))
    }

    #[napi]
    pub async fn search(
        &self,
        query: String,
        cancellation: &Cancellation,
        provider_ids: Option<Vec<String>>,
        use_cache: Option<bool>,
        timeout_ms: Option<u32>,
    ) -> Result<String> {
        let result = self
            .core
            .search_cancellable(
                query,
                provider_ids,
                use_cache.unwrap_or(true),
                timeout_ms.unwrap_or(1000) as u64,
                cancellation.inner.clone(),
                HashMap::new(),
            )
            .await
            .map_err(|error| {
                napi::Error::new(
                    Status::Cancelled,
                    format!("{}: {}", error.code, error.message),
                )
            })?;
        serde_json::to_string(&result)
            .map_err(|error| napi::Error::new(Status::GenericFailure, error.to_string()))
    }
}

#[napi]
pub fn process_documents(off_json: String, usda_json: String) -> Result<String> {
    let groups = process_core_documents(&off_json, &usda_json)
        .map_err(|error| napi::Error::new(Status::GenericFailure, error.message))?;
    serde_json::to_string(&groups)
        .map_err(|error| napi::Error::new(Status::GenericFailure, error.to_string()))
}
