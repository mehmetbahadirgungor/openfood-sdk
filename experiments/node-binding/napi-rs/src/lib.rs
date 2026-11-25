use std::{collections::HashMap, sync::Mutex, time::Duration};

use napi::{
    Env, JsFunction, Result, Status,
    bindgen_prelude::Promise,
    threadsafe_function::{ErrorStrategy, ThreadsafeFunction},
};
use napi_derive::napi;

type Provider = ThreadsafeFunction<(String, u32), ErrorStrategy::CalleeHandled>;

#[napi]
#[derive(Default)]
pub struct Client {
    providers: Mutex<HashMap<String, Provider>>,
}

#[napi]
impl Client {
    #[napi(constructor)]
    pub fn new() -> Self {
        Self::default()
    }

    #[napi]
    pub fn register(&self, id: String, callback: JsFunction, env: Env) -> Result<bool> {
        use std::collections::hash_map::Entry;
        let mut providers = self.providers.lock().unwrap();
        if let Entry::Vacant(entry) = providers.entry(id) {
            let mut provider: Provider = callback.create_threadsafe_function(
                0,
                |ctx: napi::threadsafe_function::ThreadSafeCallContext<(String, u32)>| {
                    let (query, operation) = ctx.value;
                    Ok(vec![
                        ctx.env.create_string(&query)?.into_unknown(),
                        ctx.env.create_uint32(operation)?.into_unknown(),
                    ])
                },
            )?;
            provider.unref(&env)?;
            entry.insert(provider);
            return Ok(true);
        }
        Ok(false)
    }

    #[napi]
    pub fn remove(&self, id: String) -> bool {
        self.providers.lock().unwrap().remove(&id).is_some()
    }

    #[napi]
    pub async fn search(
        &self,
        id: String,
        query: String,
        timeout_ms: u32,
        operation: u32,
    ) -> Result<String> {
        let provider = self
            .providers
            .lock()
            .unwrap()
            .get(&id)
            .cloned()
            .ok_or_else(|| napi::Error::new(Status::InvalidArg, "unknown provider"))?;
        tokio::time::timeout(Duration::from_millis(timeout_ms.into()), async move {
            let promise: Promise<String> = provider.call_async(Ok((query, operation))).await?;
            promise.await
        })
        .await
        .map_err(|_| napi::Error::new(Status::Cancelled, "provider timed out"))?
    }
}
