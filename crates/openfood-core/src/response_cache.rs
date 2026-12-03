use std::{future::Future, num::NonZeroU32, sync::Mutex, time::Duration};

use openfood_provider::{
    ProviderCursor, ProviderOptions, ProviderSearchPage, ProviderSearchRequest,
};
use openfood_types::{
    Food, FoodProjection, Gtin, LanguageFallback, QueryOptions, SdkError, SearchFilters,
};
use web_time::Instant;

use crate::{
    CacheConfig, LogLevel,
    cache::{CacheEpoch, ResponseCache},
    client::{Operation, RegisteredProvider},
};

#[derive(Clone, PartialEq, Eq, Hash)]
pub(crate) enum CachedRequest {
    Search {
        query: String,
        page_size: NonZeroU32,
        cursor: Option<ProviderCursor>,
        filters: SearchFilters,
    },
    Barcode(Gtin),
    Id(String),
}

impl From<&ProviderSearchRequest> for CachedRequest {
    fn from(request: &ProviderSearchRequest) -> Self {
        Self::Search {
            query: request.query.clone(),
            page_size: request.page_size,
            cursor: request.cursor.clone(),
            filters: request.filters.clone(),
        }
    }
}

impl CachedRequest {
    fn accepts(&self, provider: &RegisteredProvider, response: &ProviderSearchPage) -> bool {
        if response.partial_error.is_some()
            || response
                .foods
                .iter()
                .any(|food| food.identity().provider_id() != provider.info.id)
        {
            return false;
        }
        match self {
            Self::Search { cursor, .. } => {
                response.next_cursor.is_none()
                    || (provider.info.capabilities.pagination && &response.next_cursor != cursor)
            }
            Self::Barcode(gtin) => response.foods.iter().all(|food| food.gtin() == Some(gtin)),
            Self::Id(id) => {
                response.foods.len() <= 1
                    && response
                        .foods
                        .iter()
                        .all(|food| food.identity().external_id() == id)
            }
        }
    }
}

#[derive(PartialEq, Eq, Hash)]
struct CacheKey {
    generation: u64,
    request: CachedRequest,
    projection: FoodProjection,
    language: Option<String>,
    country: Option<String>,
    language_fallback: LanguageFallback,
    fallback_languages: Vec<String>,
}

pub(crate) struct ClientCache {
    started: Instant,
    contents: Mutex<ResponseCache<CacheKey, ProviderSearchPage>>,
}

impl ClientCache {
    pub(crate) fn new(config: CacheConfig) -> Self {
        Self {
            started: Instant::now(),
            contents: Mutex::new(ResponseCache::new(config)),
        }
    }

    pub(crate) fn clear(&self) {
        self.contents.lock().expect("cache lock poisoned").clear();
    }

    pub(crate) fn now(&self) -> Duration {
        self.started.elapsed()
    }
}

pub(crate) struct CacheAccess<'a> {
    cache: &'a ClientCache,
    provider: &'a RegisteredProvider,
    options: &'a ProviderOptions,
    ttl: Duration,
    log_level: LogLevel,
}

pub(crate) struct PendingCacheWrite {
    epoch: CacheEpoch,
    key: CacheKey,
}

pub(crate) enum CacheLookup {
    Hit(ProviderSearchPage),
    Miss(PendingCacheWrite),
}

impl<'a> CacheAccess<'a> {
    pub(crate) fn new(
        operation: &'a Operation,
        provider: &'a RegisteredProvider,
        options: &'a ProviderOptions,
        query: &QueryOptions,
    ) -> Option<Self> {
        let config = operation.config();
        let bypass = query
            .bypass_cache
            .or(provider.defaults.bypass_cache)
            .or(config.defaults.bypass_cache)
            .unwrap_or(false);
        if !config.cache.enabled
            || !provider.info.capabilities.restrictions.allow_caching
            || bypass
            || options.projection.includes_raw_data()
        {
            return None;
        }
        let ttl = provider.cache_ttl.unwrap_or(config.cache.ttl);
        let ttl = provider
            .limits
            .max_cache_ttl
            .map_or(ttl, |allowed| ttl.min(allowed));
        if ttl.is_zero() {
            return None;
        }
        Some(Self {
            cache: &operation.runtime().cache,
            provider,
            options,
            ttl,
            log_level: config.log_level,
        })
    }

    pub(crate) fn lookup(&self, request: CachedRequest) -> CacheLookup {
        let key = CacheKey {
            generation: self.provider.generation,
            request,
            projection: self.options.projection.clone(),
            language: self.options.language.clone(),
            country: self.options.country.clone(),
            language_fallback: self.options.language_fallback,
            fallback_languages: self.options.fallback_languages.clone(),
        };
        let mut cache = self.cache.contents.lock().expect("cache lock poisoned");
        if let Some(cached) = cache.get(&key, self.cache.now()) {
            let cached = cached.clone();
            drop(cache);
            if self.log_level == LogLevel::Debug {
                tracing::debug!(
                    provider = self.provider.info.id.as_str(),
                    "food provider cache hit"
                );
            }
            CacheLookup::Hit(cached)
        } else {
            CacheLookup::Miss(PendingCacheWrite {
                epoch: cache.epoch(),
                key,
            })
        }
    }

    pub(crate) fn store(&self, pending: PendingCacheWrite, result: &ProviderSearchPage) {
        if !pending.key.request.accepts(self.provider, result) {
            return;
        }
        let mut stored = result.clone();
        // Keep standard fields for grouping while removing opt-in data that was never requested.
        let safe = FoodProjection::new(
            openfood_types::DataProfile::Full,
            None,
            None,
            self.options.projection.includes_extensions(),
            false,
        );
        for food in &mut stored.foods {
            safe.apply(food);
        }
        self.cache
            .contents
            .lock()
            .expect("cache lock poisoned")
            .insert_if_current(
                &pending.epoch,
                pending.key,
                stored,
                self.cache.now(),
                Some(self.ttl),
            );
    }
}

pub(crate) async fn cache_or_fetch(
    operation: &Operation,
    provider: &RegisteredProvider,
    options: &ProviderOptions,
    query: &QueryOptions,
    key: CachedRequest,
    fetch: impl Future<Output = Result<ProviderSearchPage, SdkError>>,
) -> Result<ProviderSearchPage, SdkError> {
    operation.admit(provider)?;
    if options.cancellation.is_cancelled() {
        return Err(SdkError::new(openfood_types::ErrorCode::Cancelled));
    }
    let Some(cache) = CacheAccess::new(operation, provider, options, query) else {
        return fetch.await;
    };
    match cache.lookup(key) {
        CacheLookup::Hit(result) => Ok(result),
        CacheLookup::Miss(pending) => {
            let result = fetch.await?;
            cache.store(pending, &result);
            Ok(result)
        }
    }
}

pub(crate) fn lookup_page(food: Option<Food>) -> ProviderSearchPage {
    ProviderSearchPage {
        foods: food.into_iter().collect(),
        ..ProviderSearchPage::default()
    }
}
