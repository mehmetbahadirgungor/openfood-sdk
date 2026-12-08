#![cfg(not(target_arch = "wasm32"))]

use std::{
    collections::BTreeMap,
    num::NonZeroU32,
    sync::{
        Arc, Mutex,
        atomic::{AtomicUsize, Ordering},
    },
    time::Duration,
};

use futures::executor::block_on;
use openfood_core::{
    CircuitBreakerConfig, ClientConfig, LogLevel, OpenFoodClient, ProviderConfig, ProviderStatus,
    RateLimit, ResilienceConfig, RetryConfig,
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

#[test]
fn custom_shared_http_provider_with_single_attempt_quota_is_not_double_charged() {
    struct CustomHttpProvider;
    #[async_trait]
    impl FoodProvider for CustomHttpProvider {
        fn id(&self) -> &str {
            "custom_http"
        }
        fn capabilities(&self) -> ProviderCapabilities {
            ProviderCapabilities {
                id_lookup: true,
                ..ProviderCapabilities::default()
            }
        }
        async fn get_by_id(
            &self,
            id: &str,
            options: &ProviderOptions,
        ) -> Result<Option<Food>, SdkError> {
            let response = options
                .transport
                .as_ref()
                .unwrap()
                .send(
                    HttpRequest::new(
                        Method::GET,
                        Url::parse("https://example.test/item").unwrap(),
                    )
                    .unwrap(),
                    &options.cancellation,
                )
                .await?;
            assert_eq!(response.status(), StatusCode::OK);
            Ok(Some(
                Food::new(
                    FoodIdentity::new("custom_http", id, None).unwrap(),
                    "Oats",
                    Provenance::new(Timestamp::UNIX_EPOCH),
                    FoodDetails::default(),
                )
                .unwrap(),
            ))
        }
    }

    let attempts = Arc::new(AtomicUsize::new(0));
    let transport = Arc::new(FixtureTransport {
        calls: attempts.clone(),
        statuses: vec![StatusCode::OK],
        retry_after: None,
        remaining: None,
    });
    let resilience = ResilienceConfig::new(
        Duration::from_secs(1),
        RetryConfig::disabled(),
        CircuitBreakerConfig::default(),
        Some(RateLimit::new(1, Duration::from_secs(20)).unwrap()),
    )
    .unwrap();
    let client = OpenFoodClient::with_providers(
        ClientConfig {
            transport: Some(transport),
            resilience,
            ..ClientConfig::default()
        },
        [Arc::new(CustomHttpProvider) as ProviderRef],
    )
    .unwrap();
    let result = block_on(client.get_by_id(
        IdRequest {
            provider_id: "custom_http".into(),
            external_id: "1".into(),
            options: QueryOptions::default(),
        },
        &CancellationToken::new(),
    ))
    .unwrap();
    assert_eq!(result.items().len(), 1);
    assert_eq!(attempts.load(Ordering::Relaxed), 1);

    // Second request immediately hits the 1-per-20s quota.
    let second = block_on(client.get_by_id(
        IdRequest {
            provider_id: "custom_http".into(),
            external_id: "2".into(),
            options: QueryOptions::default(),
        },
        &CancellationToken::new(),
    ))
    .unwrap();
    assert_eq!(
        second.provider_results()[0]
            .outcome()
            .error()
            .unwrap()
            .code(),
        ErrorCode::RateLimit
    );
}

#[test]
fn remaining_quota_on_200_honors_retry_after_and_remove_provider_scopes_cache() {
    let attempts = Arc::new(AtomicUsize::new(0));
    let transport = Arc::new(FixtureTransport {
        calls: attempts.clone(),
        statuses: vec![StatusCode::OK],
        retry_after: Some("999999999"),
        remaining: Some("0"),
    });
    let (first_client, _) = client(
        ClientConfig {
            transport: Some(transport),
            resilience: quality(Duration::from_secs(1), 0, 5),
            ..ClientConfig::default()
        },
        Mode::HttpRead,
        None,
    );
    assert_eq!(
        lookup(&first_client, "1", QueryOptions::default())
            .items()
            .len(),
        1
    );
    let blocked = lookup(&first_client, "2", QueryOptions::default());
    let err = blocked.provider_results()[0].outcome().error().unwrap();
    assert_eq!(err.code(), ErrorCode::RateLimit);
    let retry_ms = err.details().retry_after_millis.unwrap();
    assert!(
        (999_999_900_000..=999_999_999_000).contains(&retry_ms),
        "unexpected retry_after_millis: {retry_ms}"
    );

    // Retry-After > 1 hour (7200s) is honored beyond 3600s without capping at 1h.
    let long_attempts = Arc::new(AtomicUsize::new(0));
    let long_transport = Arc::new(FixtureTransport {
        calls: long_attempts.clone(),
        statuses: vec![StatusCode::TOO_MANY_REQUESTS],
        retry_after: Some("7200"),
        remaining: None,
    });
    let (long_client, _) = client(
        ClientConfig {
            transport: Some(long_transport),
            resilience: quality(Duration::from_secs(1), 0, 5),
            ..ClientConfig::default()
        },
        Mode::HttpRead,
        None,
    );
    let first_res = lookup(&long_client, "1", QueryOptions::default());
    let first_err = first_res.provider_results()[0].outcome().error().unwrap();
    assert_eq!(first_err.code(), ErrorCode::RateLimit);
    let second_res = lookup(&long_client, "2", QueryOptions::default());
    let second_err = second_res.provider_results()[0].outcome().error().unwrap();
    assert_eq!(second_err.code(), ErrorCode::RateLimit);
    let second_retry_ms = second_err.details().retry_after_millis.unwrap();
    assert!(
        (7_000_000..=7_200_000).contains(&second_retry_ms),
        "unexpected second retry_after_millis: {second_retry_ms}"
    );
    assert_eq!(long_attempts.load(Ordering::Relaxed), 1);

    // O-04: Removing one provider leaves another provider's cached responses intact.
    let calls_a = Arc::new(AtomicUsize::new(0));
    let calls_b = Arc::new(AtomicUsize::new(0));
    struct SimpleLocal(&'static str, Arc<AtomicUsize>);
    #[async_trait]
    impl FoodProvider for SimpleLocal {
        fn id(&self) -> &str {
            self.0
        }
        fn capabilities(&self) -> ProviderCapabilities {
            ProviderCapabilities {
                id_lookup: true,
                restrictions: ProviderRestrictions {
                    allow_caching: true,
                    ..ProviderRestrictions::default()
                },
                ..ProviderCapabilities::default()
            }
        }
        async fn get_by_id(&self, id: &str, _: &ProviderOptions) -> Result<Option<Food>, SdkError> {
            self.1.fetch_add(1, Ordering::Relaxed);
            Ok(Some(
                Food::new(
                    FoodIdentity::new(self.0, id, None).unwrap(),
                    "Oats",
                    Provenance::new(Timestamp::UNIX_EPOCH),
                    FoodDetails::default(),
                )
                .unwrap(),
            ))
        }
    }
    let multi = OpenFoodClient::with_providers(
        ClientConfig::default(),
        [
            Arc::new(SimpleLocal("a", calls_a.clone())) as ProviderRef,
            Arc::new(SimpleLocal("b", calls_b.clone())) as ProviderRef,
        ],
    )
    .unwrap();
    for id in ["a", "b"] {
        block_on(multi.get_by_id(
            IdRequest {
                provider_id: id.into(),
                external_id: "1".into(),
                options: QueryOptions::default(),
            },
            &CancellationToken::new(),
        ))
        .unwrap();
    }
    multi.remove_provider("a").unwrap();
    block_on(multi.get_by_id(
        IdRequest {
            provider_id: "b".into(),
            external_id: "1".into(),
            options: QueryOptions::default(),
        },
        &CancellationToken::new(),
    ))
    .unwrap();
    assert_eq!(calls_a.load(Ordering::Relaxed), 1);
    assert_eq!(calls_b.load(Ordering::Relaxed), 1);
}

#[test]
fn cache_enforces_byte_budget_and_ignores_late_writes_from_removed_provider() {
    use openfood_core::{CacheConfig, ClientConfig};
    use openfood_types::{
        Extensions, Image, Nutrition, NutritionBasis, NutritionSet, Packaging, Unit,
    };
    use serde_json::Value;
    use std::num::NonZeroUsize;
    use tokio::sync::Notify;

    struct LargeRecordProvider(&'static str, Arc<AtomicUsize>);
    #[async_trait]
    impl FoodProvider for LargeRecordProvider {
        fn id(&self) -> &str {
            self.0
        }
        fn capabilities(&self) -> ProviderCapabilities {
            ProviderCapabilities {
                id_lookup: true,
                restrictions: ProviderRestrictions {
                    allow_caching: true,
                    allow_extensions: true,
                    ..ProviderRestrictions::default()
                },
                ..ProviderCapabilities::default()
            }
        }
        async fn get_by_id(&self, id: &str, _: &ProviderOptions) -> Result<Option<Food>, SdkError> {
            self.1.fetch_add(1, Ordering::Relaxed);
            let size = 5 * 1024 * 1024;
            let details = match self.0 {
                "media" => FoodDetails {
                    media: Some(vec![Image {
                        url: format!("https://example.test/{}", "x".repeat(size)),
                        role: Some("front".into()),
                        language: None,
                        license: None,
                    }]),
                    packaging: Some(vec![Packaging {
                        shape: Some("bottle".into()),
                        material: None,
                        quantity: None,
                    }]),
                    ..FoodDetails::default()
                },
                "reference-unit" => FoodDetails {
                    nutrition: Some(Nutrition::new(vec![
                        NutritionSet::new(
                            Some(1.0),
                            Some(Unit::new("x".repeat(size)).unwrap()),
                            NutritionBasis::StandardAmount,
                            [],
                        )
                        .unwrap(),
                    ])),
                    ..FoodDetails::default()
                },
                "extensions" => FoodDetails {
                    extensions: Some(Extensions(BTreeMap::from([(
                        "fixture".into(),
                        BTreeMap::from([(
                            "array".into(),
                            Value::Array(vec![
                                Value::Null;
                                size / std::mem::size_of::<Value>() + 1
                            ]),
                        )]),
                    )]))),
                    ..FoodDetails::default()
                },
                _ => unreachable!(),
            };
            Ok(Some(
                Food::new(
                    FoodIdentity::new(self.0, id, None).unwrap(),
                    "Large record",
                    Provenance::new(Timestamp::UNIX_EPOCH),
                    details,
                )
                .unwrap(),
            ))
        }
    }

    for provider in ["media", "reference-unit", "extensions"] {
        let calls = Arc::new(AtomicUsize::new(0));
        let client = OpenFoodClient::with_providers(
            ClientConfig::default(),
            [Arc::new(LargeRecordProvider(provider, calls.clone())) as ProviderRef],
        )
        .unwrap();
        // Four 5 MiB records exceed the 16 MiB budget, so the last lookup fetches "1" again.
        for id in ["1", "2", "3", "4", "1"] {
            block_on(client.get_by_id(
                IdRequest {
                    provider_id: provider.into(),
                    external_id: id.into(),
                    options: QueryOptions {
                        include_extensions: Some(true),
                        ..QueryOptions::default()
                    },
                },
                &CancellationToken::new(),
            ))
            .unwrap();
        }
        assert_eq!(calls.load(Ordering::Relaxed), 5, "{provider}");
    }

    // Scoped invalidation: late response from removed provider must not evict live entry in 1-slot cache.
    struct GatedProvider {
        id: &'static str,
        started: Arc<Notify>,
        release: Arc<Notify>,
        calls: Arc<AtomicUsize>,
    }
    #[async_trait]
    impl FoodProvider for GatedProvider {
        fn id(&self) -> &str {
            self.id
        }
        fn capabilities(&self) -> ProviderCapabilities {
            ProviderCapabilities {
                id_lookup: true,
                restrictions: ProviderRestrictions {
                    allow_caching: true,
                    ..ProviderRestrictions::default()
                },
                ..ProviderCapabilities::default()
            }
        }
        async fn get_by_id(&self, id: &str, _: &ProviderOptions) -> Result<Option<Food>, SdkError> {
            self.calls.fetch_add(1, Ordering::Relaxed);
            self.started.notify_one();
            self.release.notified().await;
            Ok(Some(
                Food::new(
                    FoodIdentity::new(self.id, id, None).unwrap(),
                    "Item",
                    Provenance::new(Timestamp::UNIX_EPOCH),
                    FoodDetails::default(),
                )
                .unwrap(),
            ))
        }
    }

    struct FastProvider(Arc<AtomicUsize>);
    #[async_trait]
    impl FoodProvider for FastProvider {
        fn id(&self) -> &str {
            "live"
        }
        fn capabilities(&self) -> ProviderCapabilities {
            ProviderCapabilities {
                id_lookup: true,
                restrictions: ProviderRestrictions {
                    allow_caching: true,
                    ..ProviderRestrictions::default()
                },
                ..ProviderCapabilities::default()
            }
        }
        async fn get_by_id(&self, id: &str, _: &ProviderOptions) -> Result<Option<Food>, SdkError> {
            self.0.fetch_add(1, Ordering::Relaxed);
            Ok(Some(
                Food::new(
                    FoodIdentity::new("live", id, None).unwrap(),
                    "Live Item",
                    Provenance::new(Timestamp::UNIX_EPOCH),
                    FoodDetails::default(),
                )
                .unwrap(),
            ))
        }
    }

    let rt = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap();
    rt.block_on(async {
        let started = Arc::new(Notify::new());
        let release = Arc::new(Notify::new());
        let stale_calls = Arc::new(AtomicUsize::new(0));
        let live_calls = Arc::new(AtomicUsize::new(0));
        let single_slot = Arc::new(
            OpenFoodClient::with_providers(
                ClientConfig {
                    cache: CacheConfig {
                        enabled: true,
                        max_entries: NonZeroUsize::new(1).unwrap(),
                        ttl: Duration::from_secs(60),
                    },
                    ..ClientConfig::default()
                },
                [
                    Arc::new(GatedProvider {
                        id: "stale",
                        started: started.clone(),
                        release: release.clone(),
                        calls: stale_calls.clone(),
                    }) as ProviderRef,
                    Arc::new(FastProvider(live_calls.clone())) as ProviderRef,
                ],
            )
            .unwrap(),
        );
        let client_ref = single_slot.clone();
        let inflight = tokio::spawn(async move {
            client_ref
                .get_by_id(
                    IdRequest {
                        provider_id: "stale".into(),
                        external_id: "x".into(),
                        options: QueryOptions::default(),
                    },
                    &CancellationToken::new(),
                )
                .await
                .unwrap()
        });
        started.notified().await;
        single_slot.remove_provider("stale").unwrap();
        single_slot
            .get_by_id(
                IdRequest {
                    provider_id: "live".into(),
                    external_id: "y".into(),
                    options: QueryOptions::default(),
                },
                &CancellationToken::new(),
            )
            .await
            .unwrap();
        release.notify_one();
        let _ = inflight.await.unwrap();
        // Now "live" must still be cached (calls stays 1).
        single_slot
            .get_by_id(
                IdRequest {
                    provider_id: "live".into(),
                    external_id: "y".into(),
                    options: QueryOptions::default(),
                },
                &CancellationToken::new(),
            )
            .await
            .unwrap();
        assert_eq!(stale_calls.load(Ordering::Relaxed), 1);
        assert_eq!(live_calls.load(Ordering::Relaxed), 1);
    });
}

#[test]
fn tracing_diagnostics_emit_redacted_circuit_retry_and_selection_events() {
    #[derive(Default)]
    struct Capture(Mutex<Vec<String>>);
    struct Visitor<'a>(&'a mut String);
    impl tracing::field::Visit for Visitor<'_> {
        fn record_debug(&mut self, field: &tracing::field::Field, value: &dyn std::fmt::Debug) {
            use std::fmt::Write;
            let _ = write!(self.0, "{}={:?} ", field.name(), value);
        }
    }
    impl tracing::Subscriber for Capture {
        fn enabled(&self, _: &tracing::Metadata<'_>) -> bool {
            true
        }
        fn new_span(&self, _: &tracing::span::Attributes<'_>) -> tracing::span::Id {
            tracing::span::Id::from_u64(1)
        }
        fn record(&self, _: &tracing::span::Id, _: &tracing::span::Record<'_>) {}
        fn record_follows_from(&self, _: &tracing::span::Id, _: &tracing::span::Id) {}
        fn event(&self, event: &tracing::Event<'_>) {
            let mut line = String::new();
            event.record(&mut Visitor(&mut line));
            self.0.lock().unwrap().push(line);
        }
        fn enter(&self, _: &tracing::span::Id) {}
        fn exit(&self, _: &tracing::span::Id) {}
    }

    let subscriber = Arc::new(Capture::default());
    let _guard = tracing::subscriber::set_default(subscriber.clone());
    let (client, _) = client(
        ClientConfig {
            resilience: quality(Duration::from_secs(1), 1, 1),
            log_level: LogLevel::Debug,
            ..ClientConfig::default()
        },
        Mode::Fails,
        None,
    );
    let _ = lookup(&client, "secret-item-id-999", QueryOptions::default());
    let logs = subscriber.0.lock().unwrap().join("\n");
    assert!(logs.contains("food provider selected"));
    assert!(logs.contains("retrying food provider call"));
    assert!(logs.contains("provider circuit opened"));
    assert!(!logs.contains("secret-item-id-999"));
    let _ = ProviderConfig::default();
}
