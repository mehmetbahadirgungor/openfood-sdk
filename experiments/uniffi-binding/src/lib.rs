use std::{
    collections::{HashMap, hash_map::Entry},
    sync::{Arc, Mutex},
};

uniffi::setup_scaffolding!();

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum SearchError {
    #[error("unknown provider")]
    UnknownProvider,
    #[error("provider failed: {message}")]
    ProviderFailed { message: String },
}

#[uniffi::export(with_foreign)]
#[async_trait::async_trait]
pub trait Provider: Send + Sync {
    async fn search(&self, query: String) -> Result<String, SearchError>;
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
}
