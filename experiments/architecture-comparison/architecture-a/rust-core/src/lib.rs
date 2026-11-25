use std::{
    collections::{HashMap, VecDeque},
    sync::{
        Arc, Mutex, RwLock,
        atomic::{AtomicU64, Ordering},
    },
    time::{Duration, Instant},
};

use async_trait::async_trait;
use futures::future::join_all;
use reqwest::Client as HttpClient;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use tokio::sync::watch;

pub const RETRIEVED_AT: &str = "2026-01-01T00:00:00Z";
static NEXT_OPERATION_ID: AtomicU64 = AtomicU64::new(1);

#[derive(Clone, Debug, Default, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Nutrient {
    pub value: f64,
    pub unit: String,
    pub basis: String,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Food {
    pub provider_id: String,
    pub external_id: String,
    pub gtin: Option<String>,
    pub name: String,
    #[serde(default)]
    pub brands: Vec<String>,
    #[serde(default = "default_retrieved_at")]
    pub retrieved_at: String,
    #[serde(default)]
    pub nutrients: HashMap<String, Nutrient>,
}

fn default_retrieved_at() -> String {
    RETRIEVED_AT.to_owned()
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FoodGroup {
    pub key: String,
    pub gtin: Option<String>,
    pub foods: Vec<Food>,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ProviderError {
    pub code: String,
    pub message: String,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ProviderStatus {
    pub provider_id: String,
    pub status: String,
    pub error: Option<ProviderError>,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SearchResult {
    pub groups: Vec<FoodGroup>,
    pub providers: Vec<ProviderStatus>,
    pub cache_hit: bool,
}

#[derive(Clone, Debug)]
pub struct ProviderFailure {
    pub code: String,
    pub message: String,
}

impl ProviderFailure {
    pub fn new(code: impl Into<String>, message: impl Into<String>) -> Self {
        Self {
            code: code.into(),
            message: message.into(),
        }
    }
}

#[async_trait]
pub trait FoodProvider: Send + Sync {
    async fn search(
        &self,
        query: &str,
        cancellation: Cancellation,
        operation_id: u64,
    ) -> Result<Vec<Food>, ProviderFailure>;
}

#[derive(Clone)]
pub struct Cancellation {
    signal: watch::Sender<bool>,
}

impl Default for Cancellation {
    fn default() -> Self {
        Self::new()
    }
}

impl Cancellation {
    pub fn new() -> Self {
        let (signal, _) = watch::channel(false);
        Self { signal }
    }

    pub fn cancel(&self) {
        self.signal.send_replace(true);
    }

    pub fn is_cancelled(&self) -> bool {
        *self.signal.borrow()
    }

    pub async fn cancelled(&self) {
        let mut receiver = self.signal.subscribe();
        loop {
            if *receiver.borrow() {
                return;
            }
            if receiver.changed().await.is_err() {
                return;
            }
        }
    }
}

struct HttpProvider {
    endpoint: String,
    kind: ProviderKind,
    client: HttpClient,
}

#[derive(Clone, Copy)]
enum ProviderKind {
    Off,
    Usda,
}

#[async_trait]
impl FoodProvider for HttpProvider {
    async fn search(
        &self,
        query: &str,
        cancellation: Cancellation,
        _operation_id: u64,
    ) -> Result<Vec<Food>, ProviderFailure> {
        let response = tokio::select! {
            _ = cancellation.cancelled() => return Err(ProviderFailure::new("cancelled", "provider operation was cancelled")),
            result = self.client.get(&self.endpoint).query(&[("query", query)]).send() =>
                result.map_err(|error| ProviderFailure::new("http", error.to_string()))?,
        };
        let status = response.status();
        if !status.is_success() {
            return Err(ProviderFailure::new(
                "http",
                format!("HTTP {}", status.as_u16()),
            ));
        }
        let bytes = tokio::select! {
            _ = cancellation.cancelled() => return Err(ProviderFailure::new("cancelled", "provider operation was cancelled")),
            result = response.bytes() => result.map_err(|error| ProviderFailure::new("http", error.to_string()))?,
        };
        let value: Value = serde_json::from_slice(&bytes)
            .map_err(|_| ProviderFailure::new("parse", "invalid JSON response"))?;
        match self.kind {
            ProviderKind::Off => parse_off(&value),
            ProviderKind::Usda => parse_usda(&value),
        }
    }
}

struct CacheEntry {
    expires_at: Instant,
    value: SearchResult,
}

#[derive(Default)]
struct CacheState {
    values: HashMap<String, CacheEntry>,
    order: VecDeque<String>,
}

struct OperationGuard {
    cancellations: Vec<Cancellation>,
    armed: bool,
}

impl OperationGuard {
    fn new() -> Self {
        Self {
            cancellations: Vec::new(),
            armed: true,
        }
    }

    fn add(&mut self, cancellation: Cancellation) {
        self.cancellations.push(cancellation);
    }

    fn disarm(&mut self) {
        self.armed = false;
    }
}

impl Drop for OperationGuard {
    fn drop(&mut self) {
        if self.armed {
            for cancellation in &self.cancellations {
                cancellation.cancel();
            }
        }
    }
}

impl CacheState {
    fn get(&mut self, key: &str, now: Instant) -> Option<SearchResult> {
        let entry = self.values.get(key)?;
        if entry.expires_at <= now {
            self.values.remove(key);
            self.order.retain(|candidate| candidate != key);
            return None;
        }
        let value = entry.value.clone();
        self.order.retain(|candidate| candidate != key);
        self.order.push_back(key.to_owned());
        Some(value)
    }

    fn put(&mut self, key: String, value: SearchResult, expires_at: Instant, capacity: usize) {
        self.values
            .insert(key.clone(), CacheEntry { expires_at, value });
        self.order.retain(|candidate| candidate != &key);
        self.order.push_back(key);
        while self.values.len() > capacity {
            if let Some(oldest) = self.order.pop_front() {
                self.values.remove(&oldest);
            }
        }
    }

    fn clear(&mut self) {
        self.values.clear();
        self.order.clear();
    }
}

pub struct Client {
    providers: RwLock<HashMap<String, Arc<dyn FoodProvider>>>,
    cache: Mutex<CacheState>,
    cache_capacity: usize,
    cache_ttl: Duration,
}

impl Client {
    pub fn new(
        base_url: &str,
        timeout_ms: u64,
        cache_ttl_ms: u64,
        cache_capacity: usize,
    ) -> Result<Arc<Self>, ProviderFailure> {
        let http = HttpClient::builder()
            .timeout(Duration::from_millis(timeout_ms.max(1) * 4))
            .build()
            .map_err(|error| ProviderFailure::new("configuration", error.to_string()))?;
        let client = Arc::new(Self {
            providers: RwLock::new(HashMap::new()),
            cache: Mutex::new(CacheState::default()),
            cache_capacity,
            cache_ttl: Duration::from_millis(cache_ttl_ms),
        });
        let base = base_url.trim_end_matches('/');
        client.register(
            "off",
            Arc::new(HttpProvider {
                endpoint: format!("{base}/off"),
                kind: ProviderKind::Off,
                client: http.clone(),
            }),
        )?;
        client.register(
            "usda",
            Arc::new(HttpProvider {
                endpoint: format!("{base}/usda"),
                kind: ProviderKind::Usda,
                client: http,
            }),
        )?;
        Ok(client)
    }

    pub fn register(
        &self,
        provider_id: impl Into<String>,
        provider: Arc<dyn FoodProvider>,
    ) -> Result<bool, ProviderFailure> {
        let provider_id = provider_id.into();
        if provider_id.is_empty() {
            return Err(ProviderFailure::new(
                "configuration",
                "provider id must not be empty",
            ));
        }
        let mut providers = self
            .providers
            .write()
            .map_err(|_| ProviderFailure::new("internal", "provider registry lock poisoned"))?;
        if providers.contains_key(&provider_id) {
            return Ok(false);
        }
        providers.insert(provider_id, provider);
        Ok(true)
    }

    pub fn remove(&self, provider_id: &str) -> Result<bool, ProviderFailure> {
        let removed = self
            .providers
            .write()
            .map_err(|_| ProviderFailure::new("internal", "provider registry lock poisoned"))?
            .remove(provider_id)
            .is_some();
        Ok(removed)
    }

    pub fn provider_ids(&self) -> Result<Vec<String>, ProviderFailure> {
        let mut ids = self
            .providers
            .read()
            .map_err(|_| ProviderFailure::new("internal", "provider registry lock poisoned"))?
            .keys()
            .cloned()
            .collect::<Vec<_>>();
        ids.sort();
        Ok(ids)
    }

    pub fn clear_cache(&self) -> Result<(), ProviderFailure> {
        self.cache
            .lock()
            .map_err(|_| ProviderFailure::new("internal", "cache lock poisoned"))?
            .clear();
        Ok(())
    }

    pub async fn search(
        &self,
        query: String,
        provider_ids: Option<Vec<String>>,
        use_cache: bool,
        timeout_ms: u64,
        overrides: HashMap<String, Arc<dyn FoodProvider>>,
    ) -> SearchResult {
        self.search_impl(query, provider_ids, use_cache, timeout_ms, overrides, None)
            .await
            .unwrap_or_else(|error| empty_result(Vec::new(), &error.code, &error.message))
    }

    async fn search_impl(
        &self,
        query: String,
        provider_ids: Option<Vec<String>>,
        use_cache: bool,
        timeout_ms: u64,
        overrides: HashMap<String, Arc<dyn FoodProvider>>,
        parent_cancellation: Option<Cancellation>,
    ) -> Result<SearchResult, ProviderFailure> {
        let ids = provider_ids.unwrap_or_else(|| self.provider_ids().unwrap_or_default());
        let mut ids = ids
            .into_iter()
            .filter(|id| {
                self.providers
                    .read()
                    .ok()
                    .is_some_and(|providers| providers.contains_key(id))
            })
            .collect::<Vec<_>>();
        ids.sort();
        ids.dedup();
        let key = format!("{}\0{}", query.trim().to_lowercase(), ids.join(","));
        let now = Instant::now();
        if use_cache && self.cache_capacity > 0 && self.cache_ttl > Duration::ZERO {
            if let Ok(mut cache) = self.cache.lock() {
                if let Some(mut result) = cache.get(&key, now) {
                    result.cache_hit = true;
                    return Ok(result);
                }
            }
        }

        let snapshot = {
            let providers = self
                .providers
                .read()
                .map_err(|_| ProviderFailure::new("internal", "provider registry lock poisoned"))?;
            ids.iter()
                .filter_map(|id| {
                    providers.get(id).map(|provider| {
                        (
                            id.clone(),
                            overrides
                                .get(id)
                                .cloned()
                                .unwrap_or_else(|| provider.clone()),
                        )
                    })
                })
                .collect::<Vec<_>>()
        };
        let query = Arc::<str>::from(query);
        let mut operation_guard = OperationGuard::new();
        let calls = snapshot.into_iter().map(|(provider_id, provider)| {
            let query = query.clone();
            let cancellation = Cancellation::new();
            operation_guard.add(cancellation.clone());
            let parent_cancellation = parent_cancellation.clone();
            let operation_id = NEXT_OPERATION_ID.fetch_add(1, Ordering::Relaxed);
            async move {
                let mut provider_future = Box::pin(provider.search(&query, cancellation.clone(), operation_id));
                let deadline = tokio::time::sleep(Duration::from_millis(timeout_ms.max(1)));
                tokio::pin!(deadline);
                let outcome = if let Some(parent_cancellation) = parent_cancellation {
                    tokio::select! {
                        result = &mut provider_future => result,
                        _ = &mut deadline => {
                            cancellation.cancel();
                            let _ = tokio::time::timeout(Duration::from_millis(500), &mut provider_future).await;
                            Err(ProviderFailure::new("timeout", "provider exceeded request deadline"))
                        },
                        _ = parent_cancellation.cancelled() => {
                            cancellation.cancel();
                            let _ = tokio::time::timeout(Duration::from_millis(500), &mut provider_future).await;
                            Err(ProviderFailure::new("cancelled", "search was cancelled"))
                        },
                    }
                } else {
                    tokio::select! {
                        result = &mut provider_future => result,
                        _ = &mut deadline => {
                            cancellation.cancel();
                            let _ = tokio::time::timeout(Duration::from_millis(500), &mut provider_future).await;
                            Err(ProviderFailure::new("timeout", "provider exceeded request deadline"))
                        },
                    }
                };
                match outcome {
                    Ok(foods) => (provider_id, Ok(foods)),
                    Err(error) => (provider_id, Err(error)),
                }
            }
        });
        let outcomes = join_all(calls).await;
        operation_guard.disarm();
        if parent_cancellation
            .as_ref()
            .is_some_and(Cancellation::is_cancelled)
        {
            return Err(ProviderFailure::new("cancelled", "search was cancelled"));
        }
        let mut foods = Vec::new();
        let mut statuses = Vec::new();
        let mut cacheable = true;
        for (provider_id, outcome) in outcomes {
            match outcome {
                Ok(mut provider_foods) => {
                    let mut mismatched_id = false;
                    for food in &mut provider_foods {
                        food.retrieved_at = RETRIEVED_AT.to_owned();
                        if food.provider_id != provider_id {
                            cacheable = false;
                            statuses.push(ProviderStatus {
                                provider_id: provider_id.clone(),
                                status: "error".to_owned(),
                                error: Some(ProviderError::new(
                                    "provider",
                                    "provider returned a mismatched provider id",
                                )),
                            });
                            mismatched_id = true;
                            break;
                        }
                        food.gtin = food.gtin.as_deref().and_then(normalize_gtin);
                    }
                    if !mismatched_id {
                        foods.extend(provider_foods);
                        statuses.push(ProviderStatus {
                            provider_id,
                            status: "success".to_owned(),
                            error: None,
                        });
                    }
                }
                Err(error) => {
                    cacheable = false;
                    statuses.push(ProviderStatus {
                        provider_id,
                        status: "error".to_owned(),
                        error: Some(ProviderError {
                            code: error.code,
                            message: error.message,
                        }),
                    });
                }
            }
        }
        statuses.sort_by(|left, right| left.provider_id.cmp(&right.provider_id));
        let result = SearchResult {
            groups: aggregate(foods),
            providers: statuses,
            cache_hit: false,
        };
        if use_cache && cacheable && self.cache_capacity > 0 && self.cache_ttl > Duration::ZERO {
            if let Ok(mut cache) = self.cache.lock() {
                cache.put(
                    key,
                    result.clone(),
                    Instant::now() + self.cache_ttl,
                    self.cache_capacity,
                );
            }
        }
        Ok(result)
    }

    pub async fn search_cancellable(
        &self,
        query: String,
        provider_ids: Option<Vec<String>>,
        use_cache: bool,
        timeout_ms: u64,
        cancellation: Cancellation,
        overrides: HashMap<String, Arc<dyn FoodProvider>>,
    ) -> Result<SearchResult, ProviderFailure> {
        self.search_impl(
            query,
            provider_ids,
            use_cache,
            timeout_ms,
            overrides,
            Some(cancellation),
        )
        .await
    }
}

impl ProviderError {
    fn new(code: impl Into<String>, message: impl Into<String>) -> Self {
        Self {
            code: code.into(),
            message: message.into(),
        }
    }
}

fn empty_result(ids: Vec<String>, code: &str, message: &str) -> SearchResult {
    SearchResult {
        groups: Vec::new(),
        providers: ids
            .into_iter()
            .map(|provider_id| ProviderStatus {
                provider_id,
                status: "error".to_owned(),
                error: Some(ProviderError::new(code, message)),
            })
            .collect(),
        cache_hit: false,
    }
}

fn number(value: &Value) -> Option<f64> {
    value.as_f64().filter(|number| number.is_finite())
}

fn nutrient(value: f64, unit: &str) -> Nutrient {
    Nutrient {
        value,
        unit: unit.to_owned(),
        basis: "per_100g".to_owned(),
    }
}

pub fn normalize_gtin(value: &str) -> Option<String> {
    if !matches!(value.len(), 8 | 12 | 13 | 14)
        || !value.bytes().all(|digit| digit.is_ascii_digit())
    {
        return None;
    }
    let digits = value.as_bytes();
    let mut total = 0;
    for (index, digit) in digits[..digits.len() - 1].iter().rev().enumerate() {
        total += usize::from(digit - b'0') * if index % 2 == 0 { 3 } else { 1 };
    }
    if (10 - total % 10) % 10 != usize::from(digits[digits.len() - 1] - b'0') {
        return None;
    }
    Some(format!("{:0>14}", value))
}

fn parse_off(document: &Value) -> Result<Vec<Food>, ProviderFailure> {
    let products = document
        .get("products")
        .and_then(Value::as_array)
        .ok_or_else(|| ProviderFailure::new("parse", "OFF response is missing products"))?;
    let mut foods = Vec::new();
    for product in products {
        let code = product
            .get("code")
            .and_then(Value::as_str)
            .ok_or_else(|| ProviderFailure::new("parse", "OFF product is missing code"))?;
        let mut nutrients = HashMap::new();
        let source = product.get("nutriments").and_then(Value::as_object);
        let aliases = [
            ("energy-kcal_100g", "energy", "kcal"),
            ("proteins_100g", "protein", "g"),
            ("carbohydrates_100g", "carbohydrate", "g"),
            ("sugars_100g", "sugars", "g"),
            ("fat_100g", "fat", "g"),
        ];
        if let Some(source) = source {
            for (source_key, key, unit) in aliases {
                if let Some(value) = source.get(source_key).and_then(number) {
                    nutrients.insert(key.to_owned(), nutrient(value, unit));
                }
            }
        }
        let brands = product
            .get("brands")
            .and_then(Value::as_str)
            .unwrap_or_default()
            .split(',')
            .map(str::trim)
            .filter(|brand| !brand.is_empty())
            .map(str::to_owned)
            .collect();
        foods.push(Food {
            provider_id: "off".to_owned(),
            external_id: code.to_owned(),
            gtin: normalize_gtin(code),
            name: product
                .get("product_name")
                .and_then(Value::as_str)
                .unwrap_or_default()
                .to_owned(),
            brands,
            retrieved_at: RETRIEVED_AT.to_owned(),
            nutrients,
        });
    }
    Ok(foods)
}

fn parse_usda(document: &Value) -> Result<Vec<Food>, ProviderFailure> {
    let records = document
        .get("foods")
        .and_then(Value::as_array)
        .ok_or_else(|| ProviderFailure::new("parse", "USDA response is missing foods"))?;
    let mut foods = Vec::new();
    for record in records {
        let fdc_id = record
            .get("fdcId")
            .and_then(Value::as_u64)
            .ok_or_else(|| ProviderFailure::new("parse", "USDA food is missing fdcId"))?;
        let mut nutrients = HashMap::new();
        if let Some(items) = record.get("foodNutrients").and_then(Value::as_array) {
            for item in items {
                let id = item
                    .get("nutrientId")
                    .and_then(Value::as_u64)
                    .unwrap_or_default();
                let unit = item
                    .get("unitName")
                    .and_then(Value::as_str)
                    .unwrap_or_default();
                let (key, normalized_unit) = match id {
                    1008 if unit == "kcal" => ("energy", "kcal"),
                    1003 if unit == "g" => ("protein", "g"),
                    1005 if unit == "g" => ("carbohydrate", "g"),
                    2000 if unit == "g" => ("sugars", "g"),
                    1004 if unit == "g" => ("fat", "g"),
                    _ => continue,
                };
                if let Some(value) = item.get("value").and_then(number) {
                    nutrients.insert(key.to_owned(), nutrient(value, normalized_unit));
                }
            }
        }
        let gtin = record
            .get("gtinUpc")
            .and_then(Value::as_str)
            .and_then(normalize_gtin);
        foods.push(Food {
            provider_id: "usda".to_owned(),
            external_id: fdc_id.to_string(),
            gtin,
            name: record
                .get("description")
                .and_then(Value::as_str)
                .unwrap_or_default()
                .to_owned(),
            brands: Vec::new(),
            retrieved_at: RETRIEVED_AT.to_owned(),
            nutrients,
        });
    }
    Ok(foods)
}

pub fn process_documents(
    off_json: &str,
    usda_json: &str,
) -> Result<Vec<FoodGroup>, ProviderFailure> {
    let off_document: Value = serde_json::from_str(off_json)
        .map_err(|_| ProviderFailure::new("parse", "invalid OFF JSON"))?;
    let usda_document: Value = serde_json::from_str(usda_json)
        .map_err(|_| ProviderFailure::new("parse", "invalid USDA JSON"))?;
    let foods = [parse_off(&off_document)?, parse_usda(&usda_document)?].concat();
    Ok(aggregate(foods))
}

pub fn parse_custom_json(value: &str, provider_id: &str) -> Result<Vec<Food>, ProviderFailure> {
    let mut foods: Vec<Food> = serde_json::from_str(value)
        .map_err(|error| ProviderFailure::new("parse", error.to_string()))?;
    for food in &mut foods {
        if food.provider_id != provider_id {
            return Err(ProviderFailure::new(
                "provider",
                "custom provider returned a mismatched provider id",
            ));
        }
        food.gtin = food.gtin.as_deref().and_then(normalize_gtin);
        food.retrieved_at = RETRIEVED_AT.to_owned();
    }
    Ok(foods)
}

pub fn aggregate(foods: Vec<Food>) -> Vec<FoodGroup> {
    let mut groups: HashMap<String, FoodGroup> = HashMap::new();
    for food in foods {
        let key = match &food.gtin {
            Some(gtin) => format!("gtin:{gtin}"),
            None => format!("source:{}:{}", food.provider_id, food.external_id),
        };
        groups
            .entry(key.clone())
            .or_insert_with(|| FoodGroup {
                key,
                gtin: food.gtin.clone(),
                foods: Vec::new(),
            })
            .foods
            .push(food);
    }
    let mut result = groups.into_values().collect::<Vec<_>>();
    for group in &mut result {
        group.foods.sort_by(|left, right| {
            (&left.provider_id, &left.external_id).cmp(&(&right.provider_id, &right.external_id))
        });
    }
    result.sort_by(|left, right| left.key.cmp(&right.key));
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fixture(name: &str) -> Value {
        serde_json::from_str(match name {
            "off" => include_str!("../../../fixtures/off-apple.json"),
            _ => include_str!("../../../fixtures/usda-apple.json"),
        })
        .unwrap()
    }

    #[test]
    fn parses_and_normalizes_off_and_usda_records() {
        let off = parse_off(&fixture("off")).unwrap();
        let usda = parse_usda(&fixture("usda")).unwrap();
        assert_eq!(off[0].gtin.as_deref(), Some("00036000291452"));
        assert_eq!(off[0].nutrients["energy"].unit, "kcal");
        assert_eq!(usda[0].nutrients["protein"].value, 0.26);
        let groups = aggregate([off, usda].concat());
        assert_eq!(groups.len(), 1);
        assert_eq!(groups[0].foods.len(), 2);
    }

    #[test]
    fn validates_gtin_check_digits() {
        assert_eq!(
            normalize_gtin("036000291452").as_deref(),
            Some("00036000291452")
        );
        assert_eq!(normalize_gtin("036000291453"), None);
    }
}
