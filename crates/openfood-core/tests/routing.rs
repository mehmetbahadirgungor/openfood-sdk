#![cfg(not(target_arch = "wasm32"))]

use std::{
    collections::{BTreeMap, BTreeSet},
    num::{NonZeroU32, NonZeroUsize},
    sync::{Arc, Mutex},
};

use futures::{channel::oneshot, executor::block_on, poll};
use openfood_core::{
    AsyncRanker, ClientConfig, ClientLifecycle, OpenFoodClient, ProviderConfig, RankingCandidate,
};
use openfood_provider::{
    CancellationToken, FilterCapabilities, FoodProvider, LocalizationCapabilities,
    ProviderBarcodeResult, ProviderCapabilities, ProviderCursor, ProviderOptions, ProviderRef,
    ProviderSearchPage, ProviderSearchRequest, async_trait,
};
use openfood_types::{
    BarcodeRequest, BatchItem, BatchItemOutcome, BatchRequest, DataProfile, ErrorCode,
    FallbackConfig, FallbackTrigger, Food, FoodDetails, FoodField, FoodIdentity, Gtin, IdRequest,
    InvalidRequestReason, LanguageFallback, Localization, LocalizedFood, Provenance,
    ProviderOutcome, QueryOptions, RankingStrategy, RawData, SdkError, SearchFilters,
    SearchRequest, Timestamp,
};

type Calls = Arc<Mutex<Vec<String>>>;

#[derive(Default)]
enum Mode {
    #[default]
    Normal,
    SearchError,
    CancelsItself,
    WrongIdentity,
    MixedIdentity,
    BrokenBatch,
    Wait(Mutex<Option<oneshot::Receiver<()>>>),
}

struct Fixture {
    id: &'static str,
    calls: Calls,
    capabilities: ProviderCapabilities,
    mode: Mode,
}

impl Fixture {
    fn new(id: &'static str) -> Self {
        Self {
            id,
            calls: Calls::default(),
            capabilities: ProviderCapabilities {
                text_search: true,
                barcode_lookup: true,
                id_lookup: true,
                pagination: true,
                filters: FilterCapabilities {
                    brand: true,
                    ..FilterCapabilities::default()
                },
                localization: LocalizationCapabilities {
                    language: true,
                    country: false,
                },
                max_page_size: NonZeroU32::new(2),
                ..ProviderCapabilities::default()
            },
            mode: Mode::default(),
        }
    }

    fn share(self) -> (ProviderRef, Calls) {
        let calls = self.calls.clone();
        (Arc::new(self), calls)
    }

    fn food(&self, id: &str) -> Food {
        let source = if matches!(self.mode, Mode::WrongIdentity) {
            "foreign-source"
        } else {
            self.id
        };
        Food::new(
            FoodIdentity::new(source, id, Some(gtin())).unwrap(),
            "Oats",
            Provenance::new(Timestamp::UNIX_EPOCH),
            FoodDetails {
                brands: Some(vec!["Fixture".into()]),
                description: Some("A deterministic record".into()),
                raw_data: Some(RawData::new("test-only-raw-input")),
                ..FoodDetails::default()
            },
        )
        .unwrap()
    }
}

#[async_trait]
impl FoodProvider for Fixture {
    fn id(&self) -> &str {
        self.id
    }
    fn capabilities(&self) -> ProviderCapabilities {
        self.capabilities
    }

    async fn search(
        &self,
        request: &ProviderSearchRequest,
        options: &ProviderOptions,
    ) -> Result<ProviderSearchPage, SdkError> {
        self.calls.lock().unwrap().push(format!(
            "search:{}:{}:{}",
            request.page_size,
            request
                .cursor
                .as_ref()
                .map_or("first", ProviderCursor::as_str),
            options.language.as_deref().unwrap_or("default")
        ));
        match &self.mode {
            Mode::SearchError => return Err(SdkError::new(ErrorCode::Timeout)),
            Mode::CancelsItself => {
                options.cancellation.cancel();
                futures::future::pending::<()>().await;
            }
            Mode::Wait(wait) => {
                let release = wait.lock().unwrap().take().unwrap();
                let _ = release.await;
            }
            _ => {}
        }
        let first = request.cursor.is_none();
        if matches!(self.mode, Mode::MixedIdentity) {
            let good = self.food("1");
            let foreign = Food::new(
                FoodIdentity::new("foreign-source", "2", good.gtin().cloned()).unwrap(),
                good.name(),
                good.provenance().clone(),
                good.details().clone(),
            )
            .unwrap();
            return Ok(ProviderSearchPage {
                foods: vec![good, foreign],
                total_count: Some(2),
                next_cursor: Some(ProviderCursor::new("second")),
                partial_error: None,
            });
        }
        Ok(ProviderSearchPage {
            foods: vec![self.food(if first { "1" } else { "2" })],
            total_count: Some(2),
            next_cursor: first.then(|| ProviderCursor::new("second")),
            partial_error: None,
        })
    }

    async fn get_by_barcode(
        &self,
        barcode: &Gtin,
        _options: &ProviderOptions,
    ) -> Result<ProviderBarcodeResult, SdkError> {
        assert_eq!(barcode, &gtin());
        Ok(ProviderBarcodeResult {
            foods: vec![self.food("1")],
            partial_error: Some(SdkError::new(ErrorCode::RateLimit)),
        })
    }

    async fn get_by_id(
        &self,
        id: &str,
        _options: &ProviderOptions,
    ) -> Result<Option<Food>, SdkError> {
        self.calls.lock().unwrap().push(format!("id:{id}"));
        match id {
            "absent" => Ok(None),
            "timeout" => Err(SdkError::new(ErrorCode::Timeout)),
            _ => Ok(Some(self.food(id))),
        }
    }

    async fn get_batch(
        &self,
        ids: &[String],
        _options: &ProviderOptions,
    ) -> Result<Vec<BatchItem>, SdkError> {
        self.calls
            .lock()
            .unwrap()
            .push(format!("batch:{}", ids.join(",")));
        Ok(ids
            .iter()
            .rev()
            .filter(|id| !matches!(self.mode, Mode::BrokenBatch) || id.as_str() != "omitted")
            .map(|id| {
                BatchItem::new(
                    id,
                    BatchItemOutcome::Found {
                        food: Box::new(self.food(id)),
                    },
                )
            })
            .collect())
    }
}

#[test]
fn invalid_configuration_leaves_the_client_open_without_registering_a_source() {
    let ranker_error = SdkError::invalid_request(InvalidRequestReason::MissingCustomRanker);
    assert!(matches!(OpenFoodClient::new(ClientConfig {
        defaults: QueryOptions { ranking: Some(RankingStrategy::Custom), ..QueryOptions::default() },
        ..ClientConfig::default()
    }), Err(error) if error == ranker_error));
    let client = OpenFoodClient::new(ClientConfig::default()).unwrap();
    let (provider, calls) = Fixture::new("fixture").share();
    assert_eq!(
        client.register_provider_with_config(
            provider.clone(),
            ProviderConfig {
                defaults: QueryOptions {
                    providers: Some(vec!["fixture".into()]),
                    ..QueryOptions::default()
                },
                ..ProviderConfig::default()
            }
        ),
        Err(SdkError::invalid_request(
            InvalidRequestReason::InvalidProviderDefaults
        ))
    );
    assert!(client.providers().is_empty());
    assert_eq!(client.lifecycle(), ClientLifecycle::Created);
    let token = CancellationToken::new();
    assert!(
        matches!(block_on(client.search(search(QueryOptions::default()), &token)), Err(error)
        if error == SdkError::invalid_request(InvalidRequestReason::NoEligibleProvider))
    );
    client.register_provider(provider).unwrap();
    assert!(matches!(block_on(client.search(search(QueryOptions {
        ranking: Some(RankingStrategy::Custom), ..QueryOptions::default()
    }), &token)), Err(error) if error == ranker_error));
    assert!(calls.lock().unwrap().is_empty());
}

#[test]
fn explicit_source_selection_reports_unknown_sources_and_retains_exact_single_source_counts() {
    let (provider, calls) = Fixture::new("fixture").share();
    let token = CancellationToken::new();
    let client = OpenFoodClient::with_providers(ClientConfig::default(), [provider]).unwrap();
    let run = |providers| {
        block_on(client.search(
            search(QueryOptions {
                providers: Some(providers),
                deduplicate: Some(false),
                ranking: Some(RankingStrategy::DataCompleteness),
                ..QueryOptions::default()
            }),
            &token,
        ))
    };

    let valid = run(vec!["fixture".into()]).unwrap();
    assert_eq!(valid.result().total_count(), Some(2));
    let rejected = run(vec!["missing".into(), "fixture".into()]).unwrap();
    assert!(rejected.result().is_partial());
    assert_eq!(rejected.result().items().len(), 1);
    assert_eq!(rejected.result().total_count(), None);
    assert!(
        rejected
            .result()
            .provider_results()
            .iter()
            .any(|outcome| outcome.provider_id() == "missing"
                && outcome.outcome().error()
                    == Some(&SdkError::invalid_request(
                        InvalidRequestReason::UnknownProvider
                    )))
    );
    client.remove_provider("fixture").unwrap();
    let next = block_on(valid.next_page(&token)).unwrap().unwrap();
    assert!(next.result().items().is_empty());
    assert!(!next.result().has_next_page());
    assert_eq!(calls.lock().unwrap().len(), 2);
}

#[test]
fn malformed_search_records_and_repeated_cursors_are_reported_without_discarding_valid_food() {
    let mut provider = Fixture::new("fixture");
    provider.mode = Mode::MixedIdentity;
    let token = CancellationToken::new();
    let client =
        OpenFoodClient::with_providers(ClientConfig::default(), [provider.share().0]).unwrap();
    let first = block_on(client.search(search(QueryOptions::default()), &token)).unwrap();
    assert!(first.result().has_next_page());
    let next = block_on(first.next_page(&token)).unwrap().unwrap();
    for page in [&first, &next] {
        let result = page.result();
        assert_eq!(
            result.items()[0].primary().identity().provider_id(),
            "fixture"
        );
        assert!(
            matches!(result.provider_results()[0].outcome(), ProviderOutcome::Partial {
            retrieved_count: 1, error, ..
        } if error.code() == ErrorCode::Parse)
        );
    }
    assert!(!next.result().has_next_page());
    assert!(block_on(next.next_page(&token)).unwrap().is_none());
}

fn gtin() -> Gtin {
    "036000291452".parse().unwrap()
}

fn search(options: QueryOptions) -> SearchRequest {
    SearchRequest {
        query: "oats".into(),
        options,
    }
}

fn lookup(provider_id: &str, external_id: &str) -> IdRequest {
    IdRequest {
        provider_id: provider_id.into(),
        external_id: external_id.into(),
        options: QueryOptions::default(),
    }
}

#[test]
fn native_client_operations_can_run_in_a_thread_safe_executor() {
    fn assert_send<T: Send>(_: T) {}
    let client = OpenFoodClient::new(ClientConfig::default()).unwrap();
    let cancel = CancellationToken::new();
    assert_send(client.search(search(QueryOptions::default()), &cancel));
    assert_send(client.get_by_id(lookup("fixture", "1"), &cancel));
    assert_send(client.get_by_barcode(
        BarcodeRequest {
            gtin: gtin(),
            options: QueryOptions::default(),
        },
        &cancel,
    ));
    assert_send(client.get_batch(
        BatchRequest {
            provider_id: "fixture".into(),
            external_ids: vec!["1".into()],
            options: QueryOptions::default(),
        },
        &cancel,
    ));
    assert_send(client.close());
}

#[test]
fn registry_settings_are_scoped_to_each_client() {
    let client = OpenFoodClient::new(ClientConfig {
        defaults: QueryOptions {
            provider_priorities: Some(BTreeMap::from([("fixture".into(), 7)])),
            ..QueryOptions::default()
        },
        ..ClientConfig::default()
    })
    .unwrap();
    let other = OpenFoodClient::new(ClientConfig::default()).unwrap();
    assert_eq!(client.lifecycle(), ClientLifecycle::Created);
    let (provider, _) = Fixture::new("fixture").share();
    client.register_provider(provider.clone()).unwrap();
    assert_eq!(client.lifecycle(), ClientLifecycle::Active);
    assert_eq!(client.get_provider("fixture").unwrap().priority, 7);
    assert_eq!(
        client.register_provider(provider.clone()),
        Err(SdkError::invalid_request(
            InvalidRequestReason::DuplicateProvider
        ))
    );
    assert!(other.providers().is_empty());
    other.register_provider(provider).unwrap();
    client.set_provider_priority("fixture", 9).unwrap();
    client.disable_provider("fixture").unwrap();
    let token = CancellationToken::new();
    assert_eq!(
        block_on(client.get_by_id(lookup("fixture", "1"), &token)).unwrap_err(),
        SdkError::invalid_request(InvalidRequestReason::DisabledProvider)
    );
    assert_eq!(
        block_on(other.get_by_id(lookup("fixture", "1"), &token))
            .unwrap()
            .items()
            .len(),
        1
    );
    client.enable_provider("fixture").unwrap();
    client.remove_provider("fixture").unwrap();
    assert!(client.providers().is_empty());
    block_on(client.close());
    block_on(client.close());
    assert_eq!(client.lifecycle(), ClientLifecycle::Closed);
    assert_eq!(other.lifecycle(), ClientLifecycle::Active);
    assert_eq!(
        block_on(client.get_by_id(lookup("fixture", "1"), &token))
            .unwrap_err()
            .code(),
        ErrorCode::ClientClosed
    );
}

#[test]
fn search_uses_scoped_continuations_and_explicit_priority_precedence() {
    let client = OpenFoodClient::new(ClientConfig {
        defaults: QueryOptions {
            language: Some("en".into()),
            provider_priorities: Some(BTreeMap::from([("one".into(), 8)])),
            ..QueryOptions::default()
        },
        ..ClientConfig::default()
    })
    .unwrap();
    let (first, first_calls) = Fixture::new("one").share();
    let (second, second_calls) = Fixture::new("two").share();
    client
        .register_provider_with_config(
            first,
            ProviderConfig {
                priority: Some(2),
                defaults: QueryOptions {
                    language: Some("fr".into()),
                    ..QueryOptions::default()
                },
                ..ProviderConfig::default()
            },
        )
        .unwrap();
    client.register_provider(second).unwrap();
    assert_eq!(client.get_provider("one").unwrap().priority, 2);
    let token = CancellationToken::new();
    let page = block_on(client.search(
        search(QueryOptions {
            page_size: NonZeroU32::new(3),
            ranking: Some(RankingStrategy::ProviderPriority),
            provider_priorities: Some(BTreeMap::from([("two".into(), 9)])),
            ..QueryOptions::default()
        }),
        &token,
    ))
    .unwrap();
    assert_eq!(
        page.result().items()[0].primary().identity().provider_id(),
        "two"
    );
    assert_eq!(page.result().items()[0].alternatives().len(), 1);
    assert!(page.result().has_next_page());
    assert_eq!(page.result().total_count(), None);
    assert_eq!(&*first_calls.lock().unwrap(), &["search:2:first:fr"]);
    assert_eq!(&*second_calls.lock().unwrap(), &["search:2:first:en"]);

    client.remove_provider("two").unwrap();
    let (replacement, replacement_calls) = Fixture::new("two").share();
    client.register_provider(replacement).unwrap();
    let next = block_on(page.next_page(&token)).unwrap().unwrap();
    assert!(next.result().is_partial());
    assert_eq!(
        next.result().items()[0].primary().identity().external_id(),
        "2"
    );
    assert_eq!(first_calls.lock().unwrap()[1], "search:2:second:fr");
    assert!(replacement_calls.lock().unwrap().is_empty());
    assert!(block_on(next.next_page(&token)).unwrap().is_none());
}

#[test]
fn routes_only_supported_requests_and_isolates_provider_cancellation() {
    let mut unsupported = Fixture::new("unsupported");
    unsupported.capabilities.filters = FilterCapabilities::default();
    let (unsupported, unsupported_calls) = unsupported.share();
    let mut cancelled = Fixture::new("cancelled");
    cancelled.mode = Mode::CancelsItself;
    let mut timeout = Fixture::new("timeout");
    timeout.mode = Mode::SearchError;
    let (success, success_calls) = Fixture::new("success").share();
    let client = OpenFoodClient::with_providers(
        ClientConfig::default(),
        [unsupported, cancelled.share().0, timeout.share().0, success],
    )
    .unwrap();
    let token = CancellationToken::new();
    let options = QueryOptions {
        filters: Some(SearchFilters {
            brand: Some("Fixture".into()),
            ..SearchFilters::default()
        }),
        ..QueryOptions::default()
    };
    let page = block_on(client.search(search(options.clone()), &token)).unwrap();
    let result = page.result();
    assert!(result.is_partial());
    assert_eq!(
        result.items()[0].primary().identity().provider_id(),
        "success"
    );
    assert_eq!(result.provider_results().len(), 3);
    assert!(result.provider_results().iter().any(|item| {
        item.outcome()
            .error()
            .is_some_and(|error| error.code() == ErrorCode::Cancelled)
    }));
    assert!(!token.is_cancelled());
    assert!(unsupported_calls.lock().unwrap().is_empty());
    let explicit = QueryOptions {
        providers: Some(vec!["unsupported".into()]),
        ..options
    };
    assert_eq!(
        block_on(client.search(search(explicit), &token))
            .err()
            .unwrap()
            .code(),
        ErrorCode::UnsupportedOperation
    );
    assert_eq!(success_calls.lock().unwrap().len(), 1);
}

#[test]
fn queued_work_rechecks_provider_registration_before_calling() {
    block_on(async {
        let (release, wait) = oneshot::channel();
        let mut blocked = Fixture::new("a");
        blocked.mode = Mode::Wait(Mutex::new(Some(wait)));
        let (disabled, disabled_calls) = Fixture::new("b").share();
        let (removed, removed_calls) = Fixture::new("c").share();
        let client = OpenFoodClient::with_providers(
            ClientConfig {
                max_concurrent_providers: NonZeroUsize::MIN,
                ..ClientConfig::default()
            },
            [blocked.share().0, disabled, removed],
        )
        .unwrap();
        let token = CancellationToken::new();
        let running = client.search(search(QueryOptions::default()), &token);
        futures::pin_mut!(running);
        assert!(poll!(&mut running).is_pending());
        client.remove_provider("c").unwrap();
        client.disable_provider("b").unwrap();
        release.send(()).unwrap();
        let page = running.await.unwrap();
        assert_eq!(page.result().items().len(), 1);
        assert!(page.result().is_partial());
        assert!(disabled_calls.lock().unwrap().is_empty());
        assert!(removed_calls.lock().unwrap().is_empty());
    });
}

#[test]
fn closing_cancels_and_drains_an_active_provider() {
    block_on(async {
        let (release, wait) = oneshot::channel();
        let mut blocked = Fixture::new("fixture");
        blocked.mode = Mode::Wait(Mutex::new(Some(wait)));
        let client =
            OpenFoodClient::with_providers(ClientConfig::default(), [blocked.share().0]).unwrap();
        let token = CancellationToken::new();
        let running = client.search(search(QueryOptions::default()), &token);
        futures::pin_mut!(running);
        assert!(poll!(&mut running).is_pending());
        let close = client.close();
        futures::pin_mut!(close);
        assert!(poll!(&mut close).is_pending());
        assert_eq!(client.lifecycle(), ClientLifecycle::Closing);
        assert_eq!(running.await.err().unwrap().code(), ErrorCode::Cancelled);
        assert!(release.send(()).is_err());
        close.await;
        assert_eq!(client.lifecycle(), ClientLifecycle::Closed);
        assert!(!token.is_cancelled());
    });
}

#[test]
fn batches_keep_order_duplicates_and_valid_results_from_malformed_chunks() {
    let (emulated, emulated_calls) = Fixture::new("emulated").share();
    let mut native = Fixture::new("native");
    native.capabilities.batch_lookup = true;
    native.capabilities.max_batch_size = NonZeroU32::new(2);
    native.mode = Mode::BrokenBatch;
    let (native, native_calls) = native.share();
    let client =
        OpenFoodClient::with_providers(ClientConfig::default(), [emulated, native]).unwrap();
    let token = CancellationToken::new();
    let run = |provider_id: &str, ids: &[&str]| {
        block_on(client.get_batch(
            BatchRequest {
                provider_id: provider_id.into(),
                external_ids: ids.iter().map(|id| (*id).into()).collect(),
                options: QueryOptions::default(),
            },
            &token,
        ))
        .unwrap()
    };
    let ids = ["omitted", "found", "another", "found"];
    let result = run("native", &ids);
    assert_eq!(
        result
            .items()
            .iter()
            .map(BatchItem::external_id)
            .collect::<Vec<_>>(),
        ids
    );
    assert!(result.is_partial());
    assert!(
        matches!(result.items()[0].outcome(), BatchItemOutcome::Failed { error } if error.code() == ErrorCode::Parse)
    );
    assert!(matches!(
        result.items()[1].outcome(),
        BatchItemOutcome::Found { .. }
    ));
    assert_eq!(result.items()[1], result.items()[3]);
    assert_eq!(native_calls.lock().unwrap().len(), 2);
    assert!(
        native_calls
            .lock()
            .unwrap()
            .contains(&"batch:omitted,found".into())
    );
    let result = run("emulated", &["1", "absent", "timeout", "1"]);
    assert!(matches!(
        result.items()[1].outcome(),
        BatchItemOutcome::NotFound
    ));
    assert!(
        matches!(result.items()[2].outcome(), BatchItemOutcome::Failed { error } if error.code() == ErrorCode::Timeout)
    );
    assert_eq!(result.items()[0], result.items()[3]);
    assert_eq!(
        &*emulated_calls.lock().unwrap(),
        &[
            "id:1",
            "id:absent",
            "id:timeout",
            "id:timeout",
            "id:timeout"
        ]
    );
}

#[test]
fn preserves_valid_partial_barcode_outcomes_and_rejects_foreign_records() {
    let mut invalid = Fixture::new("invalid");
    invalid.mode = Mode::WrongIdentity;
    let client = OpenFoodClient::with_providers(
        ClientConfig::default(),
        [Fixture::new("valid").share().0, invalid.share().0],
    )
    .unwrap();
    let token = CancellationToken::new();
    let result = block_on(client.get_by_barcode(
        BarcodeRequest {
            gtin: gtin(),
            options: QueryOptions::default(),
        },
        &token,
    ))
    .unwrap();
    assert!(result.is_partial());
    assert_eq!(result.items().len(), 1);
    assert!(
        matches!(result.provider_results()[0].outcome(), ProviderOutcome::Failed { error } if error.code() == ErrorCode::Parse)
    );
    assert!(
        matches!(result.provider_results()[1].outcome(), ProviderOutcome::Partial { error, .. } if error.code() == ErrorCode::RateLimit)
    );
    let bad_id = block_on(client.get_by_id(lookup("invalid", "001"), &token)).unwrap();
    assert!(bad_id.items().is_empty());
    assert!(!bad_id.is_partial());
    assert!(matches!(
        bad_id.provider_results()[0].outcome(),
        ProviderOutcome::Failed { .. }
    ));
}

#[test]
fn custom_ranking_receives_only_requested_permitted_data() {
    let client = OpenFoodClient::with_providers(
        ClientConfig {
            custom_ranker: Some(Arc::new(|food, _, _| {
                assert!(food.details().raw_data.is_none());
                assert!(food.details().description.is_none());
                42
            })),
            ..ClientConfig::default()
        },
        [Fixture::new("fixture").share().0],
    )
    .unwrap();
    let result = block_on(client.search(
        search(QueryOptions {
            profile: Some(DataProfile::Basic),
            include_raw_data: Some(true),
            ranking: Some(RankingStrategy::Custom),
            ..QueryOptions::default()
        }),
        &CancellationToken::new(),
    ))
    .unwrap();
    assert!(
        result.result().items()[0]
            .primary()
            .details()
            .raw_data
            .is_none()
    );
}

#[derive(Default)]
struct BatchRanker {
    queries: Mutex<Vec<String>>,
}

#[async_trait]
impl AsyncRanker for BatchRanker {
    async fn score(
        &self,
        candidates: &[RankingCandidate],
        query: &str,
        cancellation: &CancellationToken,
    ) -> Result<Vec<i64>, SdkError> {
        assert!(!cancellation.is_cancelled());
        assert_eq!(candidates.len(), 3);
        assert!(candidates.iter().all(|candidate| {
            candidate.food.details().raw_data.is_none()
                && candidate.food.details().description.is_none()
        }));
        self.queries.lock().unwrap().push(query.to_owned());
        match query {
            "oats" | "" => Ok(candidates
                .iter()
                .map(|item| i64::from(item.priority))
                .collect()),
            "wrong count" => Ok(vec![1, 2]),
            _ => Err(SdkError::new(ErrorCode::Authentication)),
        }
    }
}

#[test]
fn async_ranking_batches_projected_candidates_and_keeps_ties_stable() {
    block_on(async {
        let ranker = Arc::new(BatchRanker::default());
        let client = OpenFoodClient::new_with_async_ranker(
            ClientConfig {
                defaults: QueryOptions {
                    ranking: Some(RankingStrategy::Custom),
                    profile: Some(DataProfile::Basic),
                    include_raw_data: Some(true),
                    ..QueryOptions::default()
                },
                custom_ranker: Some(Arc::new(|_, _, _| panic!("async ranker takes precedence"))),
                ..ClientConfig::default()
            },
            ranker.clone(),
        )
        .unwrap();
        for (id, priority) in [("a", 2), ("b", 7), ("c", 7)] {
            client
                .register_provider(Fixture::new(id).share().0)
                .unwrap();
            client.set_provider_priority(id, priority).unwrap();
        }
        let token = CancellationToken::new();
        let first = client
            .search(search(QueryOptions::default()), &token)
            .await
            .unwrap();
        let second = first.next_page(&token).await.unwrap().unwrap();
        for page in [first, second] {
            let [group] = page.result().items() else {
                panic!("expected one GTIN group");
            };
            assert_eq!(group.primary().identity().provider_id(), "b");
            assert_eq!(
                group
                    .alternatives()
                    .iter()
                    .map(|food| food.identity().provider_id())
                    .collect::<Vec<_>>(),
                ["c", "a"],
            );
            assert!(group.primary().details().raw_data.is_none());
        }
        let barcode = client
            .get_by_barcode(
                BarcodeRequest {
                    gtin: gtin(),
                    options: QueryOptions::default(),
                },
                &token,
            )
            .await
            .unwrap();
        assert_eq!(barcode.items()[0].primary().identity().provider_id(), "b");
        assert!(barcode.is_partial());

        client
            .search(
                search(QueryOptions {
                    ranking: Some(RankingStrategy::None),
                    ..QueryOptions::default()
                }),
                &token,
            )
            .await
            .unwrap();
        assert_eq!(*ranker.queries.lock().unwrap(), ["oats", "oats", ""]);
        for (query, code) in [
            ("wrong count", ErrorCode::Parse),
            ("rejected", ErrorCode::Authentication),
        ] {
            let error = client
                .search(
                    SearchRequest {
                        query: query.into(),
                        options: QueryOptions::default(),
                    },
                    &token,
                )
                .await
                .err()
                .unwrap();
            assert_eq!(error.code(), code);
        }
    });
}

struct WaitingRanker(Mutex<Option<oneshot::Sender<CancellationToken>>>);

#[async_trait]
impl AsyncRanker for WaitingRanker {
    async fn score(
        &self,
        _candidates: &[RankingCandidate],
        _query: &str,
        cancellation: &CancellationToken,
    ) -> Result<Vec<i64>, SdkError> {
        self.0
            .lock()
            .unwrap()
            .take()
            .unwrap()
            .send(cancellation.clone())
            .unwrap();
        futures::future::pending().await
    }
}

#[test]
fn cancellation_and_close_interrupt_async_ranking_and_release_the_ranker() {
    block_on(async {
        for closing in [false, true] {
            let (start, started) = oneshot::channel();
            let ranker = Arc::new(WaitingRanker(Mutex::new(Some(start))));
            let ranker_handle = Arc::downgrade(&ranker);
            let client =
                OpenFoodClient::new_with_async_ranker(ClientConfig::default(), ranker).unwrap();
            client
                .register_provider(Fixture::new("fixture").share().0)
                .unwrap();
            let token = CancellationToken::new();
            let running = client.search(
                search(QueryOptions {
                    ranking: Some(RankingStrategy::Custom),
                    ..QueryOptions::default()
                }),
                &token,
            );
            futures::pin_mut!(running);
            assert!(poll!(&mut running).is_pending());
            let ranker_token = started.await.unwrap();
            let close = client.close();
            futures::pin_mut!(close);
            if closing {
                assert!(poll!(&mut close).is_pending());
            } else {
                token.cancel();
            }
            assert_eq!(running.await.err().unwrap().code(), ErrorCode::Cancelled);
            assert!(ranker_token.is_cancelled());
            assert_eq!(token.is_cancelled(), !closing);
            close.await;
            assert!(ranker_handle.upgrade().is_none());
            assert_eq!(client.lifecycle(), ClientLifecycle::Closed);
        }
    });
}

type SearchOutcomeFn = Box<
    dyn Fn(&ProviderSearchRequest, &ProviderOptions) -> Result<ProviderSearchPage, SdkError>
        + Send
        + Sync,
>;
type BarcodeOutcomeFn =
    Box<dyn Fn(&Gtin, &ProviderOptions) -> Result<ProviderBarcodeResult, SdkError> + Send + Sync>;

struct CustomBehavior {
    id: &'static str,
    capabilities: ProviderCapabilities,
    calls: Calls,
    search_outcome: SearchOutcomeFn,
    barcode_outcome: BarcodeOutcomeFn,
}

#[async_trait]
impl FoodProvider for CustomBehavior {
    fn id(&self) -> &str {
        self.id
    }

    fn capabilities(&self) -> ProviderCapabilities {
        self.capabilities
    }

    async fn search(
        &self,
        request: &ProviderSearchRequest,
        options: &ProviderOptions,
    ) -> Result<ProviderSearchPage, SdkError> {
        self.calls.lock().unwrap().push(format!(
            "search:{}",
            options.projection.includes(FoodField::Localization)
        ));
        (self.search_outcome)(request, options)
    }

    async fn get_by_barcode(
        &self,
        gtin: &Gtin,
        options: &ProviderOptions,
    ) -> Result<ProviderBarcodeResult, SdkError> {
        self.calls.lock().unwrap().push("barcode".into());
        (self.barcode_outcome)(gtin, options)
    }

    async fn get_by_id(
        &self,
        _external_id: &str,
        _options: &ProviderOptions,
    ) -> Result<Option<Food>, SdkError> {
        self.calls.lock().unwrap().push("id".into());
        Err(SdkError::new(ErrorCode::ProviderUnavailable))
    }
}

fn custom_food(provider: &str, id: &str, name: &str, fr_name: Option<&str>) -> Food {
    let mut details = FoodDetails {
        brands: Some(vec!["Brand".into()]),
        description: Some("Detailed description".into()),
        tags: Some(vec!["tag".into()]),
        ..FoodDetails::default()
    };
    if let Some(fr_name) = fr_name {
        details.localization = Some(Localization {
            language: Some("en".into()),
            variants: BTreeMap::from([(
                "fr".into(),
                LocalizedFood {
                    name: Some(fr_name.into()),
                    ..LocalizedFood::default()
                },
            )]),
        });
    }
    Food::new(
        FoodIdentity::new(provider, id, Some(gtin())).unwrap(),
        name,
        Provenance::new(Timestamp::UNIX_EPOCH),
        details,
    )
    .unwrap()
}

#[test]
fn configurable_fallback_handles_triggers_ordering_caps_and_non_fallback_operations() {
    let make_provider = |id: &'static str, code: Option<ErrorCode>, supports_search: bool| {
        let calls = Calls::default();
        let mut caps = ProviderCapabilities {
            text_search: supports_search,
            barcode_lookup: true,
            id_lookup: true,
            pagination: true,
            ..ProviderCapabilities::default()
        };
        if !supports_search {
            caps.text_search = false;
        }
        let provider: ProviderRef = Arc::new(CustomBehavior {
            id,
            capabilities: caps,
            calls: calls.clone(),
            search_outcome: Box::new(move |_, _| match code {
                Some(err) => Err(SdkError::new(err)),
                None => Ok(ProviderSearchPage {
                    foods: vec![custom_food(id, "1", "Oats", None)],
                    total_count: Some(1),
                    next_cursor: None,
                    partial_error: None,
                }),
            }),
            barcode_outcome: Box::new(move |_, _| match code {
                Some(err) => Err(SdkError::new(err)),
                None => Ok(ProviderBarcodeResult {
                    foods: vec![custom_food(id, "1", "Oats", None)],
                    partial_error: None,
                }),
            }),
        });
        (provider, calls)
    };

    let (primary, p_calls) = make_provider("primary", Some(ErrorCode::ProviderUnavailable), true);
    let (alt_low, low_calls) = make_provider("alt_low", None, true);
    let (alt_high, high_calls) = make_provider("alt_high", None, true);
    let (auth_fail, auth_calls) = make_provider("auth_fail", Some(ErrorCode::Authentication), true);
    let (unsupported, _) = make_provider("unsupported", None, false);
    let (empty_ok, empty_calls) = {
        let calls = Calls::default();
        let provider: ProviderRef = Arc::new(CustomBehavior {
            id: "empty_ok",
            capabilities: ProviderCapabilities {
                text_search: true,
                ..ProviderCapabilities::default()
            },
            calls: calls.clone(),
            search_outcome: Box::new(|_, _| Ok(ProviderSearchPage::default())),
            barcode_outcome: Box::new(|_, _| Ok(ProviderBarcodeResult::default())),
        });
        (provider, calls)
    };

    let client = OpenFoodClient::new(ClientConfig::default()).unwrap();
    for (provider, priority) in [
        (primary, 100),
        (alt_low, 1),
        (alt_high, 50),
        (auth_fail, -20),
        (unsupported, -30),
        (empty_ok, -10),
    ] {
        client
            .register_provider_with_config(
                provider,
                ProviderConfig {
                    priority: Some(priority),
                    ..ProviderConfig::default()
                },
            )
            .unwrap();
    }

    let token = CancellationToken::new();

    // 1. Default: no fallback on explicit single provider.
    let no_fb = block_on(client.search(
        search(QueryOptions {
            providers: Some(vec!["primary".into()]),
            ..QueryOptions::default()
        }),
        &token,
    ))
    .unwrap();
    assert!(no_fb.result().items().is_empty());
    assert!(low_calls.lock().unwrap().is_empty());
    assert!(high_calls.lock().unwrap().is_empty());

    // 2. Fallback enabled: chooses highest-priority alternative (alt_high) and stops.
    let priority_fb = block_on(client.search(
        search(QueryOptions {
            providers: Some(vec!["primary".into()]),
            fallback: Some(FallbackConfig::enabled()),
            ..QueryOptions::default()
        }),
        &token,
    ))
    .unwrap();
    assert_eq!(priority_fb.result().items().len(), 1);
    assert_eq!(
        priority_fb.result().items()[0]
            .primary()
            .identity()
            .provider_id(),
        "alt_high"
    );
    assert_eq!(high_calls.lock().unwrap().len(), 1);
    assert!(low_calls.lock().unwrap().is_empty());

    // 3. Explicit fallback provider order + max_attempts.
    let ordered_fb = block_on(client.search(
        search(QueryOptions {
            providers: Some(vec!["primary".into()]),
            fallback: Some(FallbackConfig {
                enabled: true,
                providers: Some(vec!["alt_low".into(), "alt_high".into()]),
                max_attempts: Some(1),
                ..FallbackConfig::default()
            }),
            ..QueryOptions::default()
        }),
        &token,
    ))
    .unwrap();
    assert_eq!(
        ordered_fb.result().items()[0]
            .primary()
            .identity()
            .provider_id(),
        "alt_low"
    );
    assert_eq!(low_calls.lock().unwrap().len(), 1);
    assert_eq!(high_calls.lock().unwrap().len(), 1);

    // 4. Empty success does NOT trigger fallback.
    let empty_res = block_on(client.search(
        search(QueryOptions {
            providers: Some(vec!["empty_ok".into()]),
            fallback: Some(FallbackConfig::enabled()),
            ..QueryOptions::default()
        }),
        &token,
    ))
    .unwrap();
    assert!(empty_res.result().items().is_empty());
    assert_eq!(empty_calls.lock().unwrap().len(), 1);
    assert_eq!(high_calls.lock().unwrap().len(), 1);

    // 5. Authentication does NOT trigger default fallback, DOES trigger when explicitly listed.
    let auth_no_fb = block_on(client.search(
        search(QueryOptions {
            providers: Some(vec!["auth_fail".into()]),
            fallback: Some(FallbackConfig::enabled()),
            ..QueryOptions::default()
        }),
        &token,
    ))
    .unwrap();
    assert!(auth_no_fb.result().items().is_empty());
    assert_eq!(auth_calls.lock().unwrap().len(), 1);
    assert_eq!(high_calls.lock().unwrap().len(), 1);

    let auth_with_trigger = block_on(client.search(
        search(QueryOptions {
            providers: Some(vec!["auth_fail".into()]),
            fallback: Some(FallbackConfig {
                enabled: true,
                triggers: Some(BTreeSet::from([FallbackTrigger::Authentication])),
                ..FallbackConfig::default()
            }),
            ..QueryOptions::default()
        }),
        &token,
    ))
    .unwrap();
    assert_eq!(auth_with_trigger.result().items().len(), 1);
    assert_eq!(high_calls.lock().unwrap().len(), 2);

    // 6. Explicit unsupported provider with UnsupportedOperation trigger falls back.
    let unsupported_fb = block_on(client.search(
        search(QueryOptions {
            providers: Some(vec!["unsupported".into()]),
            fallback: Some(FallbackConfig {
                enabled: true,
                providers: Some(vec!["alt_low".into()]),
                triggers: Some(BTreeSet::from([FallbackTrigger::UnsupportedOperation])),
                max_attempts: None,
            }),
            ..QueryOptions::default()
        }),
        &token,
    ))
    .unwrap();
    assert_eq!(
        unsupported_fb.result().items()[0]
            .primary()
            .identity()
            .provider_id(),
        "alt_low"
    );

    // 7. Barcode lookup falls back; get_by_id never falls back.
    let barcode_fb = block_on(client.get_by_barcode(
        BarcodeRequest {
            gtin: gtin(),
            options: QueryOptions {
                providers: Some(vec!["primary".into()]),
                fallback: Some(FallbackConfig::enabled()),
                ..QueryOptions::default()
            },
        },
        &token,
    ))
    .unwrap();
    assert_eq!(
        barcode_fb.items()[0].primary().identity().provider_id(),
        "alt_high"
    );
    let id_no_fb = block_on(client.get_by_id(
        IdRequest {
            provider_id: "primary".into(),
            external_id: "1".into(),
            options: QueryOptions {
                fallback: Some(FallbackConfig::enabled()),
                ..QueryOptions::default()
            },
        },
        &token,
    ))
    .unwrap();
    assert!(id_no_fb.items().is_empty());
    let _ = p_calls.lock().unwrap().len();
}

#[test]
fn basic_profile_retains_localization_for_selection_and_profile_overrides_lower_fields() {
    let calls = Calls::default();
    let provider: ProviderRef = Arc::new(CustomBehavior {
        id: "upstream",
        capabilities: ProviderCapabilities {
            text_search: true,
            upstream_field_selection: true,
            localization: LocalizationCapabilities {
                language: true,
                country: false,
            },
            ..ProviderCapabilities::default()
        },
        calls: calls.clone(),
        search_outcome: Box::new(|_, options| {
            let mut food = custom_food("upstream", "1", "Oats", Some("Avoine"));
            options.projection.apply(&mut food);
            Ok(ProviderSearchPage {
                foods: vec![food],
                total_count: Some(1),
                next_cursor: None,
                partial_error: None,
            })
        }),
        barcode_outcome: Box::new(|_, _| Ok(ProviderBarcodeResult::default())),
    });

    let client = OpenFoodClient::with_providers(
        ClientConfig {
            defaults: QueryOptions {
                profile: Some(DataProfile::Custom),
                fields: Some(BTreeSet::from([FoodField::Tags])),
                ..QueryOptions::default()
            },
            ..ClientConfig::default()
        },
        [provider],
    )
    .unwrap();

    // H-09: Basic + language + LanguageFallback::None still receives Localization upstream,
    // selects "fr", and strips Localization from the returned Food.
    // M-04: Request profile=Nutrition overrides inherited ClientConfig.defaults.fields (Tags).
    let basic_page = block_on(client.search(
        search(QueryOptions {
            profile: Some(DataProfile::Basic),
            language: Some("fr".into()),
            language_fallback: Some(LanguageFallback::None),
            ..QueryOptions::default()
        }),
        &CancellationToken::new(),
    ))
    .unwrap();
    let basic_item = basic_page.result().items()[0].primary();
    assert_eq!(basic_item.name(), "Avoine");
    assert!(basic_item.details().localization.is_none());
    assert!(basic_item.details().tags.is_none());

    let page = block_on(client.search(
        search(QueryOptions {
            profile: Some(DataProfile::Nutrition),
            language: Some("fr".into()),
            language_fallback: Some(LanguageFallback::None),
            ..QueryOptions::default()
        }),
        &CancellationToken::new(),
    ))
    .unwrap();
    let item = page.result().items()[0].primary();
    assert_eq!(item.name(), "Avoine");
    assert!(item.details().localization.is_none());
    assert!(item.details().tags.is_none());
    assert_eq!(
        calls.lock().unwrap().as_slice(),
        ["search:true", "search:true"]
    );
}

#[test]
fn multi_provider_page_two_omits_surviving_provider_total_count() {
    let one_page: ProviderRef = Arc::new(CustomBehavior {
        id: "one_page",
        capabilities: ProviderCapabilities {
            text_search: true,
            pagination: true,
            ..ProviderCapabilities::default()
        },
        calls: Calls::default(),
        search_outcome: Box::new(|_, _| {
            Ok(ProviderSearchPage {
                foods: vec![custom_food("one_page", "1", "Oats", None)],
                total_count: Some(1),
                next_cursor: None,
                partial_error: None,
            })
        }),
        barcode_outcome: Box::new(|_, _| Ok(ProviderBarcodeResult::default())),
    });
    let two_pages: ProviderRef = Arc::new(CustomBehavior {
        id: "two_pages",
        capabilities: ProviderCapabilities {
            text_search: true,
            pagination: true,
            ..ProviderCapabilities::default()
        },
        calls: Calls::default(),
        search_outcome: Box::new(|req, _| {
            let page = req.cursor.is_none();
            Ok(ProviderSearchPage {
                foods: vec![custom_food(
                    "two_pages",
                    if page { "1" } else { "2" },
                    "Oats",
                    None,
                )],
                total_count: Some(2),
                next_cursor: page.then(|| ProviderCursor::new("2")),
                partial_error: None,
            })
        }),
        barcode_outcome: Box::new(|_, _| Ok(ProviderBarcodeResult::default())),
    });

    let client =
        OpenFoodClient::with_providers(ClientConfig::default(), [one_page, two_pages]).unwrap();
    let token = CancellationToken::new();
    let p1 = block_on(client.search(
        search(QueryOptions {
            deduplicate: Some(false),
            ..QueryOptions::default()
        }),
        &token,
    ))
    .unwrap();
    assert_eq!(p1.result().total_count(), None);
    let p2 = block_on(p1.next_page(&token)).unwrap().unwrap();
    assert_eq!(p2.result().items().len(), 1);
    assert_eq!(p2.result().total_count(), None);
}
