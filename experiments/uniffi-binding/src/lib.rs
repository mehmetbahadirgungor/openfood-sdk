use std::{
    collections::{HashMap, hash_map::Entry},
    sync::{Arc, Mutex},
};

uniffi::setup_scaffolding!();

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum SearchError {
    #[error("unknown provider")]
    UnknownProvider,
    #[error("provider operation cancelled")]
    Cancelled,
    #[error("provider failed: {detail}")]
    ProviderFailed { detail: String },
}

#[uniffi::export(with_foreign)]
#[async_trait::async_trait]
pub trait Provider: Send + Sync {
    async fn search(&self, query: String) -> Result<String, SearchError>;
}

/// A one-shot cancellation signal owned by one operation.
#[derive(Default, uniffi::Object)]
pub struct Cancellation(tokio::sync::Notify);

#[uniffi::export]
impl Cancellation {
    #[uniffi::constructor]
    pub fn new() -> Arc<Self> {
        Arc::new(Self::default())
    }

    pub fn cancel(&self) {
        self.0.notify_one();
    }
}

#[derive(Default, uniffi::Object)]
pub struct Client {
    providers: Mutex<HashMap<String, Arc<dyn Provider>>>,
}

#[uniffi::export]
impl Client {
    #[uniffi::constructor]
    pub fn new() -> Arc<Self> {
        Arc::new(Self::default())
    }

    pub fn register(&self, id: String, provider: Arc<dyn Provider>) -> bool {
        if let Entry::Vacant(entry) = self.providers.lock().unwrap().entry(id) {
            entry.insert(provider);
            return true;
        }
        false
    }

    pub fn remove(&self, id: String) -> bool {
        let removed = self.providers.lock().unwrap().remove(&id);
        removed.is_some()
    }

    pub async fn search(&self, id: String, query: String) -> Result<String, SearchError> {
        let provider = self
            .providers
            .lock()
            .unwrap()
            .get(&id)
            .cloned()
            .ok_or(SearchError::UnknownProvider)?;
        provider.search(query).await
    }

    pub async fn search_cancellable(
        &self,
        id: String,
        query: String,
        cancellation: Arc<Cancellation>,
    ) -> Result<String, SearchError> {
        tokio::select! {
            biased;
            _ = cancellation.0.notified() => Err(SearchError::Cancelled),
            result = self.search(id, query) => result,
        }
    }
}
