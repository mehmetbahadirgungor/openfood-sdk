#![cfg(not(target_arch = "wasm32"))]

use std::{
    collections::BTreeMap,
    num::NonZeroU32,
    sync::{
        Arc,
        atomic::{AtomicUsize, Ordering},
    },
    time::Duration,
};

use futures::executor::block_on;
use openfood_core::{
    CircuitBreakerConfig, ClientConfig, OpenFoodClient, ProviderStatus, ResilienceConfig,
    RetryConfig,
};
use openfood_provider::{
    CancellationToken, FoodProvider, HttpRequest, HttpResponse, HttpTransport,
    ProviderCapabilities, ProviderLimits, ProviderOptions, ProviderRef, ProviderRestrictions,
    RequestQuota, async_trait,
};
use openfood_types::{
    BatchItemOutcome, BatchRequest, DataProfile, ErrorCode, Food, FoodDetails, FoodIdentity,
    IdRequest, LanguageFallback, Localization, LocalizedFood, Provenance, QueryOptions, RawData,
    SdkError, Timestamp,
};
use reqwest::{Method, StatusCode, Url, header::HeaderMap};

fn quality(timeout: Duration, retries: u32, threshold: u32) -> ResilienceConfig {
    ResilienceConfig::new(
        timeout,
        RetryConfig::new(retries, Duration::from_millis(1), Duration::from_millis(1)).unwrap(),
        CircuitBreakerConfig::new(threshold, Duration::from_secs(10)).unwrap(),
        None,
    )
    .unwrap()
}

fn food(id: &str) -> Food {
    Food::new(
        FoodIdentity::new("test", id, None).unwrap(),
        "Oats",
        Provenance::new(Timestamp::UNIX_EPOCH),
        FoodDetails {
            localization: Some(Localization {
                language: Some("en".into()),
                variants: BTreeMap::from([
                    (
                        "fr".into(),
                        LocalizedFood {
                            name: Some("Avoine".into()),
                            ..LocalizedFood::default()
                        },
                    ),
                    (
                        "de".into(),
                        LocalizedFood {
                            name: Some("Hafer".into()),
                            ..LocalizedFood::default()
                        },
                    ),
                ]),
            }),
            raw_data: Some(RawData::new("synthetic-response")),
            ..FoodDetails::default()
        },
    )
    .unwrap()
}

#[derive(Clone, Copy)]
enum Mode {
    Local,
    Fails,
    Pending,
    HttpRead,
    HttpPost,
}

struct Fixture {
    calls: Arc<AtomicUsize>,
    mode: Mode,
    source_ttl: Option<Duration>,
}

#[async_trait]
impl FoodProvider for Fixture {
    fn id(&self) -> &str {
        "test"
    }
    fn capabilities(&self) -> ProviderCapabilities {
        ProviderCapabilities {
            id_lookup: true,
            restrictions: ProviderRestrictions {
                allow_caching: true,
                allow_raw_data: true,
                allow_extensions: false,
            },
            ..ProviderCapabilities::default()
        }
    }
    fn limits(&self) -> ProviderLimits {
        let shared_http = matches!(self.mode, Mode::HttpRead | Mode::HttpPost);
        ProviderLimits {
            shared_http,
            max_cache_ttl: self.source_ttl,
            remaining_quota_window: shared_http.then_some(Duration::from_secs(10)),
            endpoint_quotas: if shared_http {
                BTreeMap::from([(
                    "lookup".into(),
                    RequestQuota {
                        max_attempts: NonZeroU32::new(2).unwrap(),
                        window: Duration::from_secs(10),
                    },
                )])
            } else {
                BTreeMap::new()
            },
            ..ProviderLimits::default()
        }
    }
    async fn get_by_id(
        &self,
        id: &str,
        options: &ProviderOptions,
    ) -> Result<Option<Food>, SdkError> {
        self.calls.fetch_add(1, Ordering::Relaxed);
        match self.mode {
            Mode::Fails => return Err(SdkError::new(ErrorCode::ProviderUnavailable)),
            Mode::Pending => futures::future::pending::<()>().await,
            Mode::HttpRead | Mode::HttpPost => {
                let method = if matches!(self.mode, Mode::HttpRead) {
                    Method::GET
                } else {
                    Method::POST
                };
                let response = options
                    .transport
                    .as_ref()
                    .unwrap()
                    .send(
                        HttpRequest::new(method, Url::parse("https://example.test/foods").unwrap())
                            .unwrap()
                            .with_quota_scope("lookup"),
                        &options.cancellation,
                    )
                    .await?;
                match response.status() {
                    StatusCode::OK => {}
                    StatusCode::TOO_MANY_REQUESTS => {
                        return Err(SdkError::new(ErrorCode::RateLimit));
                    }
                    _ => return Err(SdkError::new(ErrorCode::ProviderUnavailable)),
                }
            }
            Mode::Local => {}
        }
        Ok((id != "missing").then(|| food(id)))
    }
}

struct FixtureTransport {
    calls: Arc<AtomicUsize>,
    statuses: Vec<StatusCode>,
    retry_after: Option<&'static str>,
    remaining: Option<&'static str>,
}

#[async_trait]
impl HttpTransport for FixtureTransport {
    async fn send(
        &self,
        _request: HttpRequest,
        _: &CancellationToken,
    ) -> Result<HttpResponse, SdkError> {
        let index = self.calls.fetch_add(1, Ordering::Relaxed);
        let mut headers = HeaderMap::new();
        if let Some(value) = self.retry_after {
            headers.insert("retry-after", value.parse().unwrap());
        }
        if let Some(value) = self.remaining {
            headers.insert("x-ratelimit-remaining", value.parse().unwrap());
        }
        Ok(HttpResponse::new(self.statuses[index], headers, Vec::new()))
    }
}

fn client(
    config: ClientConfig,
    mode: Mode,
    source_ttl: Option<Duration>,
) -> (OpenFoodClient, Arc<AtomicUsize>) {
    let calls = Arc::new(AtomicUsize::new(0));
    let provider: ProviderRef = Arc::new(Fixture {
        calls: calls.clone(),
        mode,
        source_ttl,
    });
    (
        OpenFoodClient::with_providers(config, [provider]).unwrap(),
        calls,
    )
}

fn lookup(
    client: &OpenFoodClient,
    id: &str,
    options: QueryOptions,
) -> openfood_types::LookupResult {
    let request = IdRequest {
        provider_id: "test".into(),
        external_id: id.into(),
        options,
    };
    block_on(client.get_by_id(request, &CancellationToken::new())).unwrap()
}

#[test]
fn cache_applies_bypass_scope_invalidation_and_original_provenance() {
    let (client, calls) = client(ClientConfig::default(), Mode::Local, None);
    let basic = QueryOptions::default();
    lookup(&client, "1", basic.clone());
    let hit = lookup(&client, "1", basic.clone());
    assert_eq!(
        hit.items()[0].primary().provenance().retrieved_at,
        Timestamp::UNIX_EPOCH
    );
    assert_eq!(calls.load(Ordering::Relaxed), 1);
    let batch = block_on(client.get_batch(
        BatchRequest {
            provider_id: "test".into(),
            external_ids: vec!["1".into(), "2".into(), "missing".into()],
            options: basic.clone(),
        },
        &CancellationToken::new(),
    ))
    .unwrap();
    assert!(matches!(
        batch.items()[0].outcome(),
        BatchItemOutcome::Found { .. }
    ));
    assert!(matches!(
        batch.items()[2].outcome(),
        BatchItemOutcome::NotFound
    ));
    lookup(&client, "2", basic.clone());
    lookup(&client, "missing", basic.clone());
    assert_eq!(calls.load(Ordering::Relaxed), 3);
    let bypass = QueryOptions {
        bypass_cache: Some(true),
        ..basic.clone()
    };
    lookup(&client, "1", bypass);
    let raw = QueryOptions {
        include_raw_data: Some(true),
        ..basic.clone()
    };
    assert!(
        lookup(&client, "1", raw.clone()).items()[0]
            .primary()
            .details()
            .raw_data
            .is_some()
    );
    lookup(&client, "1", raw);
    assert_eq!(calls.load(Ordering::Relaxed), 6);
    client.clear_cache().unwrap();
    lookup(&client, "1", basic);
    assert_eq!(calls.load(Ordering::Relaxed), 7);
}

#[test]
fn mandatory_zero_ttl_and_ordered_local_fallback_are_respected() {
    let (client, calls) = client(ClientConfig::default(), Mode::Local, Some(Duration::ZERO));
    let localized = QueryOptions {
        language: Some("tr".into()),
        fallback_languages: Some(vec!["xx".into(), "FR".into(), "de".into()]),
        language_fallback: Some(LanguageFallback::None),
        profile: Some(DataProfile::Full),
        ..QueryOptions::default()
    };
    let result = lookup(&client, "1", localized.clone());
    let item = result.items()[0].primary();
    assert_eq!(item.name(), "Avoine");
    assert_eq!(
        item.details()
            .localization
            .as_ref()
            .unwrap()
            .language
            .as_deref(),
        Some("fr")
    );
    let strict = QueryOptions {
        fallback_languages: Some(vec![]),
        ..localized
    };
    assert!(lookup(&client, "1", strict).items().is_empty());
    let regional = QueryOptions {
        language: Some("FR-CA".into()),
        language_fallback: Some(LanguageFallback::None),
        ..QueryOptions::default()
    };
    assert_eq!(
        lookup(&client, "1", regional).items()[0].primary().name(),
        "Avoine"
    );
    assert_eq!(calls.load(Ordering::Relaxed), 3);
}

#[test]
fn retries_transient_custom_failures_then_opens_the_circuit() {
    let (client, calls) = client(
        ClientConfig {
            resilience: quality(Duration::from_secs(1), 2, 1),
            ..ClientConfig::default()
        },
        Mode::Fails,
        None,
    );
    let result = lookup(&client, "1", QueryOptions::default());
    assert_eq!(
        result.provider_results()[0]
            .outcome()
            .error()
            .unwrap()
            .code(),
        ErrorCode::ProviderUnavailable
    );
    assert_eq!(calls.load(Ordering::Relaxed), 3);
    assert_eq!(
        client.get_provider("test").unwrap().status,
        ProviderStatus::Unavailable
    );
    let blocked = lookup(&client, "1", QueryOptions::default());
    assert!(
        blocked.provider_results()[0]
            .outcome()
            .error()
            .unwrap()
            .details()
            .retry_after_millis
            .is_some()
    );
    assert_eq!(calls.load(Ordering::Relaxed), 3);
}

#[test]
fn timeout_releases_a_custom_provider_that_never_completes() {
    let (client, calls) = client(
        ClientConfig {
            resilience: quality(Duration::from_millis(10), 1, 5),
            ..ClientConfig::default()
        },
        Mode::Pending,
        None,
    );
    let result = lookup(&client, "1", QueryOptions::default());
    assert_eq!(
        result.provider_results()[0]
            .outcome()
            .error()
            .unwrap()
            .code(),
        ErrorCode::Timeout
    );
    assert_eq!(calls.load(Ordering::Relaxed), 1);
    block_on(client.close());
}

#[test]
fn shared_http_applies_retries_and_quotas_to_physical_attempts() {
    let attempts = Arc::new(AtomicUsize::new(0));
    let transport = Arc::new(FixtureTransport {
        calls: attempts.clone(),
        statuses: vec![StatusCode::SERVICE_UNAVAILABLE, StatusCode::OK],
        retry_after: None,
        remaining: None,
    });
    let (client, calls) = client(
        ClientConfig {
            transport: Some(transport),
            resilience: quality(Duration::from_secs(1), 2, 5),
            ..ClientConfig::default()
        },
        Mode::HttpRead,
        None,
    );
    assert_eq!(
        lookup(&client, "1", QueryOptions::default()).items().len(),
        1
    );
    assert_eq!(calls.load(Ordering::Relaxed), 1);
    assert_eq!(attempts.load(Ordering::Relaxed), 2);
    let blocked = lookup(&client, "2", QueryOptions::default());
    assert_eq!(
        blocked.provider_results()[0]
            .outcome()
            .error()
            .unwrap()
            .code(),
        ErrorCode::RateLimit
    );
    assert_eq!(attempts.load(Ordering::Relaxed), 2);
}

#[test]
fn shared_http_neither_retries_unmarked_posts_nor_overruns_retry_after() {
    for (mode, statuses, retry_after, expected) in [
        (
            Mode::HttpPost,
            vec![StatusCode::SERVICE_UNAVAILABLE],
            None,
            ErrorCode::ProviderUnavailable,
        ),
        (
            Mode::HttpRead,
            vec![StatusCode::TOO_MANY_REQUESTS],
            Some("10"),
            ErrorCode::RateLimit,
        ),
    ] {
        let attempts = Arc::new(AtomicUsize::new(0));
        let transport = Arc::new(FixtureTransport {
            calls: attempts.clone(),
            statuses,
            retry_after,
            remaining: None,
        });
        let (client, _) = client(
            ClientConfig {
                transport: Some(transport),
                resilience: quality(Duration::from_secs(1), 2, 5),
                ..ClientConfig::default()
            },
            mode,
            None,
        );
        let result = lookup(&client, "1", QueryOptions::default());
        assert_eq!(
            result.provider_results()[0]
                .outcome()
                .error()
                .unwrap()
                .code(),
            expected
        );
        if expected == ErrorCode::RateLimit {
            let blocked = lookup(&client, "2", QueryOptions::default());
            assert_eq!(
                blocked.provider_results()[0]
                    .outcome()
                    .error()
                    .unwrap()
                    .code(),
                ErrorCode::RateLimit
            );
        }
        assert_eq!(attempts.load(Ordering::Relaxed), 1);
    }
}

#[test]
fn shared_http_respects_upstreams_report_of_exhausted_quota() {
    let attempts = Arc::new(AtomicUsize::new(0));
    let transport = Arc::new(FixtureTransport {
        calls: attempts.clone(),
        statuses: vec![StatusCode::OK],
        retry_after: None,
        remaining: Some("0"),
    });
    let (client, _) = client(
        ClientConfig {
            transport: Some(transport),
            resilience: quality(Duration::from_secs(1), 2, 5),
            ..ClientConfig::default()
        },
        Mode::HttpRead,
        None,
    );
    assert_eq!(
        lookup(&client, "1", QueryOptions::default()).items().len(),
        1
    );
    let blocked = lookup(&client, "2", QueryOptions::default());
    assert_eq!(
        blocked.provider_results()[0]
            .outcome()
            .error()
            .unwrap()
            .code(),
        ErrorCode::RateLimit
    );
    assert_eq!(attempts.load(Ordering::Relaxed), 1);
}
