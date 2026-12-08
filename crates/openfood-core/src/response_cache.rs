use std::{
    future::Future,
    mem,
    num::NonZeroU32,
    sync::{
        Mutex,
        atomic::{AtomicBool, Ordering},
    },
    time::Duration,
};

#[cfg(target_arch = "wasm32")]
use std::rc::Rc as Shared;
#[cfg(not(target_arch = "wasm32"))]
use std::sync::Arc as Shared;

use openfood_provider::{
    ProviderCursor, ProviderOptions, ProviderSearchPage, ProviderSearchRequest,
};
use openfood_types::{
    Food, FoodField, FoodProjection, Gtin, LanguageFallback, LocalizedFood, NutrientAmount,
    NutrientId, QueryOptions, SdkError, SearchFilters,
};
use serde_json::Value;
use web_time::Instant;

use crate::{
    CacheConfig, LogLevel,
    cache::{CacheEpoch, DEFAULT_MAX_CACHE_BYTES, ResponseCache},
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
                .any(|food| food.identity().provider_id() != provider.meta.id)
        {
            return false;
        }
        match self {
            Self::Search { cursor, .. } => {
                response.next_cursor.is_none()
                    || (provider.meta.capabilities.pagination && &response.next_cursor != cursor)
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

#[derive(Clone, PartialEq, Eq, Hash)]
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
    contents: Mutex<ResponseCache<CacheKey, Shared<ProviderSearchPage>>>,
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

    pub(crate) fn clear_provider(&self, generation: u64, active: &AtomicBool) {
        let mut contents = self.contents.lock().expect("cache lock poisoned");
        active.store(false, Ordering::Release);
        contents.remove_matching(|key| key.generation == generation);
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
    Hit(Shared<ProviderSearchPage>),
    Miss(Box<PendingCacheWrite>),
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
            .or(provider.meta.defaults.bypass_cache)
            .or(config.defaults.bypass_cache)
            .unwrap_or(false);
        if !config.cache.enabled
            || !provider.meta.capabilities.restrictions.allow_caching
            || bypass
            || options.projection.includes_raw_data()
        {
            return None;
        }
        let ttl = provider.meta.cache_ttl.unwrap_or(config.cache.ttl);
        let ttl = provider
            .meta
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
            generation: self.provider.meta.generation,
            request,
            projection: self.options.projection.clone(),
            language: self.options.language.clone(),
            country: self.options.country.clone(),
            language_fallback: self.options.language_fallback,
            fallback_languages: self.options.fallback_languages.clone(),
        };
        let cached = {
            let mut cache = self.cache.contents.lock().expect("cache lock poisoned");
            if !self.provider.meta.active.load(Ordering::Acquire) {
                return CacheLookup::Miss(Box::new(PendingCacheWrite {
                    epoch: cache.epoch(),
                    key,
                }));
            }
            if let Some(cached) = cache.get_cloned(&key, self.cache.now()) {
                Some(cached)
            } else {
                return CacheLookup::Miss(Box::new(PendingCacheWrite {
                    epoch: cache.epoch(),
                    key,
                }));
            }
        };
        let cached = cached.expect("cache hit present");
        if self.log_level == LogLevel::Debug {
            tracing::debug!(
                provider = self.provider.meta.id.as_str(),
                "food provider cache hit"
            );
        }
        CacheLookup::Hit(cached)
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
        let bytes = estimate_key_bytes(&pending.key).saturating_add(estimate_page_bytes(&stored));
        let stored = Shared::new(stored);
        let mut contents = self.cache.contents.lock().expect("cache lock poisoned");
        if !self.provider.meta.active.load(Ordering::Acquire) {
            return;
        }
        contents.insert_if_current(
            &pending.epoch,
            pending.key,
            stored,
            self.cache.now(),
            Some(self.ttl),
            bytes,
        );
    }
}

fn estimate_key_bytes(key: &CacheKey) -> usize {
    let request = match &key.request {
        CachedRequest::Search {
            query,
            cursor,
            filters,
            ..
        } => {
            query.capacity()
                + cursor.as_ref().map_or(0, |cursor| cursor.as_str().len())
                + filters.brand.as_ref().map_or(0, String::capacity)
                + filters.category.as_ref().map_or(0, String::capacity)
                + filters.country.as_ref().map_or(0, String::capacity)
        }
        CachedRequest::Barcode(gtin) => gtin.as_str().len(),
        CachedRequest::Id(id) => id.capacity(),
    };
    // A field selector cannot contain more than this many distinct fields.
    let field_selector = estimate_tree_bytes::<FoodField>(FoodField::ALL.len());
    let nutrient_selector = key.projection.nutrients().map_or(0, |ids| {
        estimate_tree_bytes::<NutrientId>(ids.len())
            + ids.iter().map(|id| id.as_str().len()).sum::<usize>()
    });
    mem::size_of_val(key)
        + request
        + field_selector
        + nutrient_selector
        + key.language.as_ref().map_or(0, String::capacity)
        + key.country.as_ref().map_or(0, String::capacity)
        + estimate_string_slice(&key.fallback_languages)
}

fn estimate_page_bytes(page: &ProviderSearchPage) -> usize {
    let mut total = mem::size_of::<ProviderSearchPage>()
        + (page.foods.capacity() - page.foods.len()) * mem::size_of::<Food>()
        + page
            .next_cursor
            .as_ref()
            .map_or(0, |cursor| cursor.as_str().len());
    for food in &page.foods {
        total = total.saturating_add(estimate_food_bytes(food));
    }
    total.max(1)
}

fn estimate_string_slice(strings: &[String]) -> usize {
    strings
        .iter()
        .map(|s| s.capacity() + mem::size_of::<String>())
        .sum()
}

fn estimate_tree_bytes<T>(entries: usize) -> usize {
    if entries == 0 {
        return 0;
    }
    // Charge inline entries, spare slots in partially filled nodes, and their links.
    let slots = entries.saturating_mul(3).saturating_add(12);
    slots.saturating_mul(mem::size_of::<T>() + 2 * mem::size_of::<usize>())
}

fn estimate_json_bytes(root: &Value) -> usize {
    let mut bytes = 0_usize;
    let mut pending = vec![root];
    while let Some(value) = pending.pop() {
        let allocation = match value {
            Value::String(text) => text.capacity(),
            Value::Array(items) => items.capacity().saturating_mul(mem::size_of::<Value>()),
            Value::Object(fields) => estimate_tree_bytes::<(String, Value)>(fields.len())
                .saturating_add(fields.keys().map(String::capacity).sum()),
            Value::Number(number) if mem::needs_drop::<serde_json::Number>() => {
                // Cargo feature unification can give arbitrary-precision numbers owned text.
                number.to_string().len()
            }
            _ => 0,
        };
        bytes = bytes.saturating_add(allocation);
        if bytes > DEFAULT_MAX_CACHE_BYTES {
            return bytes;
        }
        match value {
            Value::Array(items) => pending.extend(items),
            Value::Object(fields) => pending.extend(fields.values()),
            _ => {}
        }
    }
    bytes
}

fn estimate_nutrition_source(source: &openfood_types::NutritionSource) -> usize {
    source.name().map_or(0, str::len) + source.reference().map_or(0, str::len)
}

fn estimate_food_bytes(food: &Food) -> usize {
    let details = food.details();
    let mut bytes = mem::size_of::<Food>()
        + food.identity().provider_id().len()
        + food.identity().external_id().len()
        + food.gtin().map_or(0, |gtin| gtin.as_str().len())
        + food.name().len()
        + food
            .provenance()
            .source_url
            .as_ref()
            .map_or(0, String::capacity)
        + food
            .provenance()
            .license
            .as_ref()
            .map_or(0, String::capacity);
    for slice in [
        &details.brands,
        &details.categories,
        &details.tags,
        &details.additives,
    ]
    .into_iter()
    .flatten()
    {
        bytes = bytes.saturating_add(estimate_string_slice(slice));
    }
    for opt in [&details.description, &details.manufacturer]
        .into_iter()
        .flatten()
    {
        bytes = bytes.saturating_add(opt.capacity());
    }
    if let Some(nutrition) = &details.nutrition {
        for set in nutrition.sets() {
            bytes = bytes.saturating_add(mem::size_of_val(set));
            bytes = bytes.saturating_add(set.unit().map_or(0, |unit| unit.as_str().len()));
            bytes = bytes.saturating_add(set.serving_id().map_or(0, str::len));
            if let openfood_types::PreparationState::Other(other) = set.preparation() {
                bytes = bytes.saturating_add(other.capacity());
            }
            if let Some(source) = set.source() {
                bytes = bytes.saturating_add(estimate_nutrition_source(source));
            }
            bytes = bytes.saturating_add(estimate_tree_bytes::<(NutrientId, NutrientAmount)>(
                set.nutrients().len(),
            ));
            bytes = bytes.saturating_add(
                set.nutrients()
                    .iter()
                    .map(|(id, amount)| {
                        let source_bytes = amount.source().map_or(0, estimate_nutrition_source);
                        let qualifier_bytes = match amount.qualifier() {
                            Some(openfood_types::NutrientQualifier::Other(other)) => {
                                other.capacity()
                            }
                            _ => 0,
                        };
                        id.as_str().len()
                            + amount.unit().as_str().len()
                            + source_bytes
                            + qualifier_bytes
                    })
                    .sum::<usize>(),
            );
        }
    }
    if let Some(servings) = &details.servings {
        bytes = bytes.saturating_add(
            servings
                .iter()
                .map(|s| {
                    s.id().len()
                        + s.unit().as_str().len()
                        + s.details().description.as_ref().map_or(0, String::capacity)
                        + mem::size_of_val(s)
                })
                .sum::<usize>(),
        );
    }
    if let Some(ingredients) = &details.ingredients {
        bytes = bytes.saturating_add(ingredients.text.as_ref().map_or(0, String::capacity));
        if let Some(items) = &ingredients.items {
            bytes = bytes.saturating_add(estimate_string_slice(items));
        }
    }
    if let Some(allergens) = &details.allergens {
        for slice in [&allergens.contains, &allergens.traces]
            .into_iter()
            .flatten()
        {
            bytes = bytes.saturating_add(estimate_string_slice(slice));
        }
    }
    if let Some(media) = &details.media {
        bytes = bytes.saturating_add(
            media
                .iter()
                .map(|img| {
                    mem::size_of_val(img)
                        + img.url.capacity()
                        + img.role.as_ref().map_or(0, String::capacity)
                        + img.language.as_ref().map_or(0, String::capacity)
                        + img.license.as_ref().map_or(0, String::capacity)
                })
                .sum::<usize>(),
        );
    }
    if let Some(packaging) = &details.packaging {
        bytes = bytes.saturating_add(
            packaging
                .iter()
                .map(|pkg| {
                    mem::size_of_val(pkg)
                        + pkg.shape.as_ref().map_or(0, String::capacity)
                        + pkg.material.as_ref().map_or(0, String::capacity)
                        + pkg.quantity.as_ref().map_or(0, String::capacity)
                })
                .sum::<usize>(),
        );
    }
    if let Some(localization) = &details.localization {
        bytes = bytes.saturating_add(localization.language.as_ref().map_or(0, String::capacity));
        bytes = bytes.saturating_add(estimate_tree_bytes::<(String, LocalizedFood)>(
            localization.variants.len(),
        ));
        for (lang, variant) in &localization.variants {
            bytes = bytes
                .saturating_add(lang.capacity())
                .saturating_add(variant.name.as_ref().map_or(0, String::capacity))
                .saturating_add(variant.description.as_ref().map_or(0, String::capacity))
                .saturating_add(
                    variant
                        .ingredients_text
                        .as_ref()
                        .map_or(0, String::capacity),
                );
        }
    }
    if let Some(extensions) = &details.extensions {
        bytes = bytes.saturating_add(estimate_tree_bytes::<(
            String,
            std::collections::BTreeMap<String, Value>,
        )>(extensions.0.len()));
        for (ns, fields) in &extensions.0 {
            bytes = bytes
                .saturating_add(ns.capacity())
                .saturating_add(estimate_tree_bytes::<(String, Value)>(fields.len()));
            for (k, v) in fields {
                bytes = bytes
                    .saturating_add(k.capacity())
                    .saturating_add(estimate_json_bytes(v));
                if bytes > DEFAULT_MAX_CACHE_BYTES {
                    return bytes;
                }
            }
        }
    }
    if let Some(raw) = &details.raw_data {
        bytes = bytes.saturating_add(raw.as_str().len());
    }
    bytes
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
        CacheLookup::Hit(result) => Ok((*result).clone()),
        CacheLookup::Miss(pending) => {
            let result = fetch.await?;
            cache.store(*pending, &result);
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
