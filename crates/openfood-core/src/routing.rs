use std::{
    cmp::Reverse,
    collections::{BTreeMap, BTreeSet},
    future::Future,
    sync::atomic::{AtomicBool, Ordering},
};

#[cfg(target_arch = "wasm32")]
use std::rc::Rc as Shared;
#[cfg(not(target_arch = "wasm32"))]
use std::sync::Arc as Shared;

use futures::{FutureExt, StreamExt, pin_mut, select_biased, stream::FuturesUnordered};
use openfood_provider::{
    BatchSupport, CancellationToken, ProviderCursor, ProviderOptions, ProviderSearchPage,
    ProviderSearchRequest,
};
use openfood_types::{
    BarcodeRequest, BatchItem, BatchItemOutcome, BatchRequest, BatchResult, DEFAULT_PAGE_SIZE,
    DataProfile, ErrorCode, FallbackConfig, Food, FoodField, FoodGroup, FoodProjection, IdRequest,
    InvalidRequestReason, LanguageFallback, LookupResult, ProviderOutcome, ProviderResult,
    QueryOptions, RankingStrategy, SdkError, SearchFilters, SearchRequest, SearchResult,
};

use crate::{
    ClientConfig, OpenFoodClient, RankerRef, RankingCandidate,
    aggregation::{Aggregation, aggregate},
    client::{Operation, RegisteredProvider, unknown_provider},
    policy::{Budget, PolicyTransport, circuit_error},
    response_cache::{CacheAccess, CacheLookup, CachedRequest, cache_or_fetch, lookup_page},
};

#[derive(Clone)]
struct Continuation {
    id: String,
    generation: u64,
    cursor: ProviderCursor,
}

/// One search page and the provider-scoped continuation for that search.
pub struct SearchPage {
    result: SearchResult,
    request: SearchRequest,
    next: Vec<Continuation>,
    single_provider: bool,
    client: OpenFoodClient,
}

impl SearchPage {
    pub fn result(&self) -> &SearchResult {
        &self.result
    }

    /// Retrieves another page only when requested. A replacement provider never receives an old cursor.
    pub async fn next_page(
        &self,
        cancellation: &CancellationToken,
    ) -> Result<Option<Self>, SdkError> {
        if self.next.is_empty() {
            return Ok(None);
        }
        self.client
            .search_page(
                &self.request,
                Some(&self.next),
                Some(self.single_provider),
                cancellation,
            )
            .await
            .map(Some)
    }
}

struct Route {
    provider: RegisteredProvider,
    cursor: Option<ProviderCursor>,
}

struct RoutedResult {
    records: Vec<RankingCandidate>,
    projection: FoodProjection,
    outcome: ProviderResult,
    next: Option<Continuation>,
}

impl OpenFoodClient {
    pub async fn search(
        &self,
        request: SearchRequest,
        cancellation: &CancellationToken,
    ) -> Result<SearchPage, SdkError> {
        request.validate()?;
        self.search_page(&request, None, None, cancellation).await
    }

    async fn search_page(
        &self,
        request: &SearchRequest,
        next: Option<&[Continuation]>,
        previous_single: Option<bool>,
        cancellation: &CancellationToken,
    ) -> Result<SearchPage, SdkError> {
        let (operation, registrations) = self.begin()?;
        let config = operation.config();
        let aggregation = aggregation(&operation, &request.options)?;
        let fallback = request
            .options
            .fallback
            .as_ref()
            .or(config.defaults.fallback.as_ref());
        let filters = |provider: &RegisteredProvider| {
            selected(
                &request.options.filters,
                &provider.meta.defaults.filters,
                &config.defaults.filters,
            )
            .cloned()
            .unwrap_or_default()
        };
        let supported = |provider: &RegisteredProvider| {
            provider.meta.capabilities.text_search
                && provider
                    .meta
                    .capabilities
                    .filters
                    .supports(&filters(provider))
        };
        let PlannedRoutes {
            routes,
            rejected,
            remaining,
        } = routes(
            registrations,
            selected_providers(config, &request.options),
            next,
            if next.is_none() { fallback } else { None },
            supported,
        )?;
        let token = cancellation.child_token();
        let _cancel_on_drop = token.clone().drop_guard();
        let mut results = cancellable(&operation, &token, async {
            let mut work = OrderedWork::new(config);
            for (index, route) in routes.into_iter().enumerate() {
                let filters = filters(&route.provider);
                let token = &token;
                let operation = &operation;
                work.push(async move {
                    (
                        index,
                        run_search(operation, request, route, filters, token).await,
                    )
                })
                .await;
            }
            Ok(work.finish().await)
        })
        .await?;
        if next.is_none()
            && let Some(fallback) = fallback
            && should_fallback(Some(fallback), &results, &rejected, &operation, &token)
        {
            let candidates = fallback_candidates(remaining, fallback, &request.options, supported);
            cancellable(&operation, &token, async {
                for route in candidates {
                    if config.log_level >= crate::LogLevel::Info {
                        tracing::info!(
                            provider = route.provider.meta.id.as_str(),
                            "falling back to alternative provider"
                        );
                    }
                    let filters = filters(&route.provider);
                    let outcome = run_search(&operation, request, route, filters, &token).await;
                    let succeeded = matches!(
                        outcome.outcome.outcome(),
                        ProviderOutcome::Success { .. } | ProviderOutcome::Partial { .. }
                    );
                    results.push(outcome);
                    if succeeded {
                        break;
                    }
                }
                Ok(())
            })
            .await?;
        }
        let (foods, outcomes, next) = combine(
            results,
            rejected,
            &aggregation,
            &request.query,
            &operation,
            &token,
        )
        .await?;
        let single_provider = previous_single.unwrap_or(outcomes.len() == 1);
        // A source count need not count exact SDK groups when deduplication is enabled.
        let total_count = match outcomes.as_slice() {
            [only] if single_provider && !aggregation.deduplicate => match only.outcome() {
                ProviderOutcome::Success { total_count, .. } => *total_count,
                _ => None,
            },
            _ => None,
        };
        Ok(SearchPage {
            result: SearchResult::new(foods, total_count, !next.is_empty(), outcomes),
            request: request.clone(),
            next,
            single_provider,
            client: self.clone(),
        })
    }

    pub async fn get_by_barcode(
        &self,
        request: BarcodeRequest,
        cancellation: &CancellationToken,
    ) -> Result<LookupResult, SdkError> {
        request.validate()?;
        let (operation, registrations) = self.begin()?;
        let aggregation = aggregation(&operation, &request.options)?;
        let config = operation.config();
        let fallback = request
            .options
            .fallback
            .as_ref()
            .or(config.defaults.fallback.as_ref());
        let supported = |provider: &RegisteredProvider| provider.meta.capabilities.barcode_lookup;
        let PlannedRoutes {
            routes,
            rejected,
            remaining,
        } = routes(
            registrations,
            selected_providers(config, &request.options),
            None,
            fallback,
            supported,
        )?;
        let token = cancellation.child_token();
        let _cancel_on_drop = token.clone().drop_guard();
        let run_barcode = |route: Route| {
            let operation = &operation;
            let query = &request.options;
            let gtin = &request.gtin;
            let token = &token;
            async move {
                let (options, final_projection) =
                    provider_options(operation.config(), &route.provider, query, token);
                let fetch = async {
                    let backend = &route.provider.meta.provider;
                    provider_call(operation, &route.provider, &options, |attempt| async move {
                        backend.get_by_barcode(gtin, &attempt).await
                    })
                    .await
                    .map(|result| ProviderSearchPage {
                        foods: result.foods,
                        partial_error: result.partial_error,
                        ..ProviderSearchPage::default()
                    })
                };
                let outcome = cache_or_fetch(
                    operation,
                    &route.provider,
                    &options,
                    query,
                    CachedRequest::Barcode(gtin.clone()),
                    fetch,
                )
                .await;
                routed_result(
                    operation.config(),
                    query,
                    route,
                    final_projection,
                    outcome,
                    |food| food.gtin() == Some(gtin),
                )
            }
        };
        let mut results = cancellable(&operation, &token, async {
            let mut work = OrderedWork::new(config);
            for (index, route) in routes.into_iter().enumerate() {
                work.push(async move { (index, run_barcode(route).await) })
                    .await;
            }
            Ok(work.finish().await)
        })
        .await?;
        if let Some(fallback) = fallback
            && should_fallback(Some(fallback), &results, &rejected, &operation, &token)
        {
            let candidates = fallback_candidates(remaining, fallback, &request.options, supported);
            cancellable(&operation, &token, async {
                for route in candidates {
                    if config.log_level >= crate::LogLevel::Info {
                        tracing::info!(
                            provider = route.provider.meta.id.as_str(),
                            "falling back to alternative provider"
                        );
                    }
                    let outcome = run_barcode(route).await;
                    let succeeded = matches!(
                        outcome.outcome.outcome(),
                        ProviderOutcome::Success { .. } | ProviderOutcome::Partial { .. }
                    );
                    results.push(outcome);
                    if succeeded {
                        break;
                    }
                }
                Ok(())
            })
            .await?;
        }
        let (foods, outcomes, _) =
            combine(results, rejected, &aggregation, "", &operation, &token).await?;
        Ok(LookupResult::new(foods, outcomes))
    }

    pub async fn get_by_id(
        &self,
        request: IdRequest,
        cancellation: &CancellationToken,
    ) -> Result<LookupResult, SdkError> {
        request.validate()?;
        let (operation, mut registrations) = self.begin()?;
        let provider = explicit_provider(&mut registrations, &request.provider_id, |provider| {
            provider.meta.capabilities.id_lookup
        })?;
        let token = cancellation.child_token();
        let _cancel_on_drop = token.clone().drop_guard();
        let (options, final_projection) =
            provider_options(operation.config(), &provider, &request.options, &token);
        let outcome = cancellable(&operation, &token, async {
            let fetch = async {
                let backend = &provider.meta.provider;
                let external_id = request.external_id.as_str();
                provider_call(&operation, &provider, &options, |attempt| async move {
                    backend.get_by_id(external_id, &attempt).await
                })
                .await
                .map(lookup_page)
            };
            Ok(cache_or_fetch(
                &operation,
                &provider,
                &options,
                &request.options,
                CachedRequest::Id(request.external_id.clone()),
                fetch,
            )
            .await)
        })
        .await?;
        let result = routed_result(
            operation.config(),
            &request.options,
            Route {
                provider,
                cursor: None,
            },
            final_projection,
            outcome,
            |food| food.identity().external_id() == request.external_id,
        );
        let foods = result
            .records
            .into_iter()
            .map(|mut record| {
                result.projection.apply(&mut record.food);
                FoodGroup::new(record.food, Vec::new())
            })
            .collect();
        Ok(LookupResult::new(foods, vec![result.outcome]))
    }

    pub async fn get_batch(
        &self,
        request: BatchRequest,
        cancellation: &CancellationToken,
    ) -> Result<BatchResult, SdkError> {
        request.validate()?;
        let (operation, mut registrations) = self.begin()?;
        let provider = explicit_provider(&mut registrations, &request.provider_id, |provider| {
            provider.meta.capabilities.batch_support() != BatchSupport::Unsupported
        })?;
        let token = cancellation.child_token();
        let _cancel_on_drop = token.clone().drop_guard();
        let (options, final_projection) =
            provider_options(operation.config(), &provider, &request.options, &token);
        let mut seen = BTreeSet::new();
        let unique: Vec<_> = request
            .external_ids
            .iter()
            .filter(|id| seen.insert(id.as_str()))
            .cloned()
            .collect();
        let outcomes = cancellable(&operation, &token, async {
            operation.admit(&provider)?;
            Ok(run_cached_batch(&operation, &provider, &options, &request.options, &unique).await)
        })
        .await?;
        let outcomes = outcomes.into_iter().map(|mut outcome| {
            if let BatchItemOutcome::Found { food } = &mut outcome {
                if !localize(food, operation.config(), &provider, &request.options) {
                    return BatchItemOutcome::NotFound;
                }
                final_projection.apply(food);
            }
            outcome
        });
        let mut by_id: BTreeMap<_, _> = unique.into_iter().zip(outcomes).collect();
        let mut remaining = BTreeMap::new();
        for id in &request.external_ids {
            *remaining.entry(id).or_insert(0_usize) += 1;
        }
        let items = request
            .external_ids
            .iter()
            .map(|id| {
                let count = remaining.get_mut(id).expect("batch ID is counted");
                *count -= 1;
                let outcome = if *count == 0 {
                    by_id.remove(id)
                } else {
                    by_id.get(id).cloned()
                };
                BatchItem::new(
                    id.clone(),
                    outcome.expect("every unique batch ID has a result"),
                )
            })
            .collect();
        Ok(BatchResult::new(request.provider_id, items))
    }
}

fn selected<'a, T>(
    request: &'a Option<T>,
    provider: &'a Option<T>,
    defaults: &'a Option<T>,
) -> Option<&'a T> {
    request.as_ref().or(provider.as_ref()).or(defaults.as_ref())
}

fn aggregation(operation: &Operation, request: &QueryOptions) -> Result<Aggregation, SdkError> {
    let config = operation.config();
    let ranking = request
        .ranking
        .or(config.defaults.ranking)
        .unwrap_or_default();
    if ranking == RankingStrategy::Custom
        && config.custom_ranker.is_none()
        && operation.runtime().async_ranker.is_none()
    {
        return Err(SdkError::invalid_request(
            InvalidRequestReason::MissingCustomRanker,
        ));
    }
    Ok(Aggregation {
        ranking,
        deduplicate: request
            .deduplicate
            .or(config.defaults.deduplicate)
            .unwrap_or(true),
        custom_ranker: config.custom_ranker.clone(),
    })
}

fn selected_providers<'a>(
    config: &'a ClientConfig,
    query: &'a QueryOptions,
) -> Option<&'a [String]> {
    query
        .providers
        .as_deref()
        .or(config.defaults.providers.as_deref())
}

fn resolve_projection(
    config: &ClientConfig,
    provider: &RegisteredProvider,
    query: &QueryOptions,
) -> FoodProjection {
    let layers = [query, &provider.meta.defaults, &config.defaults];
    let (profile_layer, profile) = layers
        .iter()
        .enumerate()
        .find_map(|(index, layer)| layer.profile.map(|profile| (index, profile)))
        .unwrap_or((layers.len() - 1, DataProfile::Basic));
    let scope = if profile == DataProfile::Custom {
        &layers[..]
    } else {
        &layers[..=profile_layer]
    };
    let fields = scope
        .iter()
        .find_map(|layer| layer.fields.as_ref())
        .cloned();
    let nutrients = scope
        .iter()
        .find_map(|layer| layer.nutrients.as_ref())
        .cloned();
    let capabilities = provider.meta.capabilities;
    FoodProjection::new(
        profile,
        fields,
        nutrients,
        capabilities.restrictions.allow_extensions
            && selected(
                &query.include_extensions,
                &provider.meta.defaults.include_extensions,
                &config.defaults.include_extensions,
            )
            .copied()
            .unwrap_or(false),
        capabilities.restrictions.allow_raw_data
            && selected(
                &query.include_raw_data,
                &provider.meta.defaults.include_raw_data,
                &config.defaults.include_raw_data,
            )
            .copied()
            .unwrap_or(false),
    )
}

fn provider_options(
    config: &ClientConfig,
    provider: &RegisteredProvider,
    query: &QueryOptions,
    cancellation: &CancellationToken,
) -> (ProviderOptions, FoodProjection) {
    let defaults = &config.defaults;
    let local = &provider.meta.defaults;
    let capabilities = provider.meta.capabilities;
    let requested_language =
        selected(&query.language, &local.language, &defaults.language).cloned();
    let country = selected(&query.country, &local.country, &defaults.country).cloned();
    let final_projection = resolve_projection(config, provider, query);
    let upstream_projection =
        if capabilities.upstream_field_selection && requested_language.is_some() {
            final_projection.with_field(FoodField::Localization)
        } else {
            final_projection.clone()
        };
    let options = ProviderOptions {
        projection: upstream_projection,
        language: requested_language.filter(|_| capabilities.localization.language),
        country: country.filter(|_| capabilities.localization.country),
        language_fallback: if capabilities.localization.language {
            selected(
                &query.language_fallback,
                &local.language_fallback,
                &defaults.language_fallback,
            )
            .copied()
            .unwrap_or_default()
        } else {
            LanguageFallback::Original
        },
        fallback_languages: selected(
            &query.fallback_languages,
            &local.fallback_languages,
            &defaults.fallback_languages,
        )
        .filter(|_| capabilities.localization.language)
        .cloned()
        .unwrap_or_default(),
        cancellation: cancellation.child_token(),
        transport: config.transport.clone(),
    };
    (options, final_projection)
}

fn localize(
    food: &mut Food,
    config: &ClientConfig,
    provider: &RegisteredProvider,
    query: &QueryOptions,
) -> bool {
    let defaults = &config.defaults;
    let local = &provider.meta.defaults;
    let Some(language) = selected(&query.language, &local.language, &defaults.language) else {
        return true;
    };
    let fallback = selected(
        &query.language_fallback,
        &local.language_fallback,
        &defaults.language_fallback,
    )
    .copied()
    .unwrap_or_default();
    let alternatives = selected(
        &query.fallback_languages,
        &local.fallback_languages,
        &defaults.fallback_languages,
    )
    .map_or(&[][..], Vec::as_slice);
    food.select_language(language, alternatives, fallback)
}

fn explicit_provider(
    registrations: &mut BTreeMap<String, RegisteredProvider>,
    id: &str,
    supported: impl Fn(&RegisteredProvider) -> bool,
) -> Result<RegisteredProvider, SdkError> {
    let provider = registrations.remove(id).ok_or_else(unknown_provider)?;
    if !provider.enabled {
        return Err(SdkError::invalid_request(
            InvalidRequestReason::DisabledProvider,
        ));
    }
    if !supported(&provider) {
        return Err(SdkError::new(ErrorCode::UnsupportedOperation));
    }
    Ok(provider)
}

struct PlannedRoutes {
    routes: Vec<Route>,
    rejected: Vec<ProviderResult>,
    remaining: BTreeMap<String, RegisteredProvider>,
}

fn routes(
    mut registrations: BTreeMap<String, RegisteredProvider>,
    explicit: Option<&[String]>,
    continuations: Option<&[Continuation]>,
    fallback: Option<&FallbackConfig>,
    supported: impl Fn(&RegisteredProvider) -> bool,
) -> Result<PlannedRoutes, SdkError> {
    let mut routes = Vec::new();
    let mut rejected = Vec::new();
    if let Some(continuations) = continuations {
        for continuation in continuations {
            let result = explicit_provider(&mut registrations, &continuation.id, &supported);
            match result {
                Ok(provider) if provider.meta.generation == continuation.generation => {
                    routes.push(Route {
                        provider,
                        cursor: Some(continuation.cursor.clone()),
                    })
                }
                Ok(_) => rejected.push(failure(&continuation.id, unknown_provider())),
                Err(error) => rejected.push(failure(&continuation.id, error)),
            }
        }
    } else if let Some(ids) = explicit {
        for id in ids {
            match explicit_provider(&mut registrations, id, &supported) {
                Ok(provider) => routes.push(Route {
                    provider,
                    cursor: None,
                }),
                Err(error)
                    if ids.len() == 1
                        && !fallback
                            .is_some_and(|cfg| cfg.enabled && cfg.matches_error(error.code())) =>
                {
                    return Err(error);
                }
                Err(error) => rejected.push(failure(id, error)),
            }
        }
    } else {
        let mut selected_ids = Vec::new();
        for (id, provider) in &registrations {
            if provider.enabled && supported(provider) {
                selected_ids.push(id.clone());
            }
        }
        for id in selected_ids {
            if let Some(provider) = registrations.remove(&id) {
                routes.push(Route {
                    provider,
                    cursor: None,
                });
            }
        }
        if routes.is_empty() {
            return Err(SdkError::invalid_request(
                InvalidRequestReason::NoEligibleProvider,
            ));
        }
    }
    Ok(PlannedRoutes {
        routes,
        rejected,
        remaining: registrations,
    })
}

fn should_fallback(
    fallback: Option<&FallbackConfig>,
    results: &[RoutedResult],
    rejected: &[ProviderResult],
    operation: &Operation,
    token: &CancellationToken,
) -> bool {
    let Some(fallback) = fallback.filter(|cfg| cfg.enabled) else {
        return false;
    };
    if token.is_cancelled() || operation.stopping().is_cancelled() {
        return false;
    }
    let mut matched = false;
    for outcome in results.iter().map(|r| &r.outcome).chain(rejected.iter()) {
        match outcome.outcome() {
            ProviderOutcome::Success { .. } | ProviderOutcome::Partial { .. } => return false,
            ProviderOutcome::Failed { error } => {
                if matches!(error.code(), ErrorCode::Cancelled | ErrorCode::ClientClosed) {
                    return false;
                }
                if fallback.matches_error(error.code()) {
                    matched = true;
                }
            }
            _ => {}
        }
    }
    matched
}

fn fallback_candidates(
    registrations: BTreeMap<String, RegisteredProvider>,
    fallback: &FallbackConfig,
    query: &QueryOptions,
    supported: impl Fn(&RegisteredProvider) -> bool,
) -> Vec<Route> {
    let mut eligible: BTreeMap<String, RegisteredProvider> = registrations
        .into_iter()
        .filter(|(_, provider)| provider.enabled && supported(provider))
        .collect();
    let mut candidates = Vec::new();
    if let Some(ids) = fallback.providers.as_ref().filter(|ids| !ids.is_empty()) {
        for id in ids {
            if let Some(provider) = eligible.remove(id) {
                candidates.push(Route {
                    provider,
                    cursor: None,
                });
            }
        }
    } else {
        let mut sorted: Vec<_> = eligible.into_values().collect();
        sorted.sort_by_key(|provider| {
            let priority = query
                .provider_priorities
                .as_ref()
                .and_then(|items| items.get(&provider.meta.id))
                .copied()
                .unwrap_or(provider.priority);
            (Reverse(priority), provider.meta.id.clone())
        });
        candidates.extend(sorted.into_iter().map(|provider| Route {
            provider,
            cursor: None,
        }));
    }
    if let Some(limit) = fallback.max_attempts {
        candidates.truncate(limit as usize);
    }
    candidates
}

fn failure(id: &str, error: SdkError) -> ProviderResult {
    ProviderResult::new(id, ProviderOutcome::Failed { error })
}

async fn cancellable<T>(
    operation: &Operation,
    token: &CancellationToken,
    work: impl Future<Output = Result<T, SdkError>>,
) -> Result<T, SdkError> {
    let stopped = operation.stopping().cancelled().fuse();
    let cancelled = token.cancelled().fuse();
    let work = work.fuse();
    pin_mut!(stopped, cancelled, work);
    select_biased! {
        () = stopped => {
            token.cancel();
            Err(SdkError::new(ErrorCode::Cancelled))
        },
        () = cancelled => Err(SdkError::new(ErrorCode::Cancelled)),
        result = work => {
            if operation.stopping().is_cancelled() {
                token.cancel();
            }
            if token.is_cancelled() {
                return Err(SdkError::new(ErrorCode::Cancelled));
            }
            result
        },
    }
}

struct OrderedWork<F, T> {
    pending: FuturesUnordered<F>,
    finished: Vec<(usize, T)>,
    limit: usize,
}

impl<F: Future<Output = (usize, T)>, T> OrderedWork<F, T> {
    fn new(config: &ClientConfig) -> Self {
        Self {
            pending: FuturesUnordered::new(),
            finished: Vec::new(),
            limit: config.max_concurrent_providers.get(),
        }
    }

    async fn push(&mut self, future: F) {
        if self.pending.len() == self.limit {
            self.finished.extend(self.pending.next().await);
        }
        self.pending.push(future);
    }

    async fn finish(mut self) -> Vec<T> {
        while let Some(finished) = self.pending.next().await {
            self.finished.push(finished);
        }
        self.finished.sort_unstable_by_key(|(index, _)| *index);
        self.finished
            .into_iter()
            .map(|(_, outcome)| outcome)
            .collect()
    }
}

async fn provider_call<T, F: Future<Output = Result<T, SdkError>>>(
    operation: &Operation,
    provider: &RegisteredProvider,
    options: &ProviderOptions,
    call: impl Fn(ProviderOptions) -> F,
) -> Result<T, SdkError> {
    operation.admit(provider)?;
    let cancellation = &options.cancellation;
    let _cancel_on_drop = cancellation.clone().drop_guard();
    if cancellation.is_cancelled() {
        return Err(SdkError::new(ErrorCode::Cancelled));
    }
    let policy = &provider.meta.policy;
    let permit = policy.breaker.admit(policy.now()).map_err(circuit_error)?;
    if permit.is_probe() {
        policy.report_transition(crate::resilience::CircuitTransition::HalfOpen);
    }
    if operation.config().log_level == crate::LogLevel::Debug {
        tracing::debug!(
            provider = provider.meta.id.as_str(),
            "food provider selected"
        );
    }
    let invoked = Shared::new(AtomicBool::new(false));
    let budget = Shared::new(Budget::new(policy.config.timeout()));
    let result = budget
        .run(cancellation, async {
            let mut retries = 0;
            loop {
                if !provider.meta.limits.shared_http {
                    policy
                        .wait_for_quota(None, false, false, &budget, cancellation)
                        .await?;
                }
                operation.admit(provider)?;
                let attempted = Shared::new(AtomicBool::new(false));
                let precharged = Shared::new(AtomicBool::new(!provider.meta.limits.shared_http));
                let mut attempt = options.clone();
                attempt.cancellation = cancellation.child_token();
                let _attempt_guard = attempt.cancellation.clone().drop_guard();
                if let Some(inner) = attempt.transport.take() {
                    attempt.transport = Some(Shared::new(PolicyTransport {
                        inner,
                        policy: provider.meta.policy.clone(),
                        attempted: attempted.clone(),
                        precharged,
                        budget: budget.clone(),
                        lifetime: attempt.cancellation.clone(),
                    }));
                }
                let attempt_cancel = attempt.cancellation.clone();
                invoked.store(true, Ordering::Relaxed);
                let result = attempt_cancel
                    .run_until_cancelled(call(attempt))
                    .await
                    .ok_or_else(|| SdkError::new(ErrorCode::Cancelled))?;
                if attempt_cancel.is_cancelled() || cancellation.is_cancelled() {
                    return Err(SdkError::new(ErrorCode::Cancelled));
                }
                if let Err(error) = &result
                    && !provider.meta.limits.shared_http
                    && !attempted.load(Ordering::Relaxed)
                {
                    policy.observe_retry_after(None, error);
                    if budget
                        .retry(policy, error, &mut retries, cancellation)
                        .await?
                    {
                        continue;
                    }
                }
                return result;
            }
        })
        .await;
    if result.is_err() && !invoked.load(Ordering::Relaxed) {
        permit.abandon(policy.now());
    } else if let Some(transition) = permit.complete(policy.now(), result.as_ref().err()) {
        policy.report_transition(transition);
    }
    policy.report(
        result.as_ref().err(),
        operation.config().log_level,
        &provider.meta.id,
    );
    result
}

async fn run_search(
    operation: &Operation,
    request: &SearchRequest,
    route: Route,
    filters: SearchFilters,
    cancellation: &CancellationToken,
) -> RoutedResult {
    let config = operation.config();
    let provider = &route.provider;
    let (options, final_projection) =
        provider_options(config, provider, &request.options, cancellation);
    let mut page_size = selected(
        &request.options.page_size,
        &provider.meta.defaults.page_size,
        &config.defaults.page_size,
    )
    .copied()
    .unwrap_or(DEFAULT_PAGE_SIZE);
    if let Some(max) = provider.meta.capabilities.max_page_size {
        page_size = page_size.min(max);
    }
    let upstream = ProviderSearchRequest {
        query: request.query.clone(),
        page_size,
        cursor: route.cursor.clone(),
        filters,
    };
    let backend = &provider.meta.provider;
    let request_ref = &upstream;
    let fetch = provider_call(operation, provider, &options, |attempt| async move {
        backend.search(request_ref, &attempt).await
    });
    let outcome = cache_or_fetch(
        operation,
        provider,
        &options,
        &request.options,
        CachedRequest::from(&upstream),
        fetch,
    )
    .await;
    routed_result(
        config,
        &request.options,
        route,
        final_projection,
        outcome,
        |_| true,
    )
}

fn routed_result(
    config: &ClientConfig,
    query: &QueryOptions,
    route: Route,
    projection: FoodProjection,
    outcome: Result<ProviderSearchPage, SdkError>,
    valid_identity: impl Fn(&Food) -> bool,
) -> RoutedResult {
    let provider = route.provider;
    let id = provider.meta.id.clone();
    let mut page = match outcome {
        Ok(page) => page,
        Err(error) => {
            return RoutedResult {
                records: Vec::new(),
                projection,
                outcome: failure(&id, error),
                next: None,
            };
        }
    };
    let before = page.foods.len();
    page.foods
        .retain(|food| food.identity().provider_id() == id && valid_identity(food));
    if before != 0 && page.foods.is_empty() {
        return RoutedResult {
            records: Vec::new(),
            projection,
            outcome: failure(&id, SdkError::new(ErrorCode::Parse)),
            next: None,
        };
    }
    if page.foods.len() != before {
        page.partial_error
            .get_or_insert_with(|| SdkError::new(ErrorCode::Parse));
    }
    if page.next_cursor.is_some()
        && (!provider.meta.capabilities.pagination || page.next_cursor == route.cursor)
    {
        page.next_cursor = None;
        page.partial_error
            .get_or_insert_with(|| SdkError::new(ErrorCode::Parse));
    }
    let priority = query
        .provider_priorities
        .as_ref()
        .and_then(|items| items.get(&id))
        .copied()
        .unwrap_or(provider.priority);
    let valid_count = page.foods.len();
    page.foods
        .retain_mut(|food| localize(food, config, &provider, query));
    if page.foods.len() != valid_count {
        page.total_count = None;
    }
    let retrieved_count = u32::try_from(page.foods.len()).unwrap_or(u32::MAX);
    let outcome = if let Some(error) = page.partial_error {
        ProviderOutcome::Partial {
            retrieved_count,
            total_count: page.total_count,
            error,
        }
    } else {
        ProviderOutcome::Success {
            retrieved_count,
            total_count: page.total_count,
        }
    };
    let next = page.next_cursor.map(|cursor| Continuation {
        id: id.clone(),
        generation: provider.meta.generation,
        cursor,
    });
    RoutedResult {
        records: page
            .foods
            .into_iter()
            .map(|food| RankingCandidate { food, priority })
            .collect(),
        projection,
        outcome: ProviderResult::new(id, outcome),
        next,
    }
}

async fn combine(
    results: Vec<RoutedResult>,
    mut outcomes: Vec<ProviderResult>,
    aggregation: &Aggregation,
    query: &str,
    operation: &Operation,
    token: &CancellationToken,
) -> Result<(Vec<FoodGroup>, Vec<ProviderResult>, Vec<Continuation>), SdkError> {
    let mut projections = BTreeMap::new();
    let mut next = Vec::new();
    let mut foods = Vec::new();
    for RoutedResult {
        records,
        projection,
        outcome,
        next: continuation,
    } in results
    {
        projections.insert(outcome.provider_id().to_owned(), projection);
        outcomes.push(outcome);
        next.extend(continuation);
        foods.extend(records);
    }
    let project = |mut food: Food| {
        projections[food.identity().provider_id()].apply(&mut food);
        food
    };
    let async_ranker = operation.runtime().async_ranker.as_ref();
    if aggregation.ranking == RankingStrategy::Custom
        && let Some(ranker) = async_ranker
        && !foods.is_empty()
    {
        let scores = cancellable(operation, token, async {
            let candidates: Vec<_> = foods
                .iter()
                .map(|record| RankingCandidate {
                    food: project(record.food.clone()),
                    priority: record.priority,
                })
                .collect();
            ranker.score(&candidates, query, token).await
        })
        .await?;
        if scores.len() != foods.len() {
            return Err(SdkError::new(ErrorCode::Parse));
        }
        let mut scored: Vec<_> = foods.into_iter().zip(scores).collect();
        scored.sort_by_key(|(_, score)| Reverse(*score));
        foods = scored.into_iter().map(|(food, _)| food).collect();
    }
    let local_ranking = Aggregation {
        ranking: aggregation.ranking,
        deduplicate: aggregation.deduplicate,
        custom_ranker: if aggregation.ranking == RankingStrategy::Custom && async_ranker.is_none() {
            aggregation.custom_ranker.as_ref().map(|ranker| {
                let projections = projections.clone();
                let ranker = ranker.clone();
                // Preserve conflict evidence for grouping, while the consumer sees only selected data.
                let callback: RankerRef = Shared::new(move |food: &Food, query: &str, priority| {
                    let mut projected = food.clone();
                    projections[food.identity().provider_id()].apply(&mut projected);
                    ranker(&projected, query, priority)
                });
                callback
            })
        } else {
            None
        },
    };
    let groups = aggregate(foods, query, &local_ranking, &projections)
        .into_iter()
        .map(|group| {
            let (primary, alternatives) = group.into_parts();
            FoodGroup::new(
                project(primary),
                alternatives.into_iter().map(project).collect(),
            )
        })
        .collect();
    Ok((groups, outcomes, next))
}

async fn run_cached_batch(
    operation: &Operation,
    provider: &RegisteredProvider,
    options: &ProviderOptions,
    query: &QueryOptions,
    ids: &[String],
) -> Vec<BatchItemOutcome> {
    let Some(cache) = CacheAccess::new(operation, provider, options, query) else {
        return run_batch(operation, provider, options, ids).await;
    };
    let mut hits = BTreeMap::new();
    let mut missing = Vec::new();
    let mut writes = Vec::new();
    for (index, id) in ids.iter().enumerate() {
        match cache.lookup(CachedRequest::Id(id.clone())) {
            CacheLookup::Hit(result) => {
                let outcome = match result.foods.first().cloned() {
                    Some(food) => BatchItemOutcome::Found {
                        food: Box::new(food),
                    },
                    None => BatchItemOutcome::NotFound,
                };
                hits.insert(index, outcome);
            }
            CacheLookup::Miss(write) => {
                missing.push(id.clone());
                writes.push(write);
            }
        }
    }
    let mut fetched = run_batch(operation, provider, options, &missing)
        .await
        .into_iter()
        .zip(writes);
    (0..ids.len())
        .map(|index| {
            if let Some(outcome) = hits.remove(&index) {
                return outcome;
            }
            let (outcome, write) = fetched
                .next()
                .expect("every uncached batch item has an outcome");
            match &outcome {
                BatchItemOutcome::Found { food } => {
                    cache.store(*write, &lookup_page(Some((**food).clone())))
                }
                BatchItemOutcome::NotFound => cache.store(*write, &lookup_page(None)),
                _ => {}
            }
            outcome
        })
        .collect()
}

async fn run_batch(
    operation: &Operation,
    provider: &RegisteredProvider,
    options: &ProviderOptions,
    ids: &[String],
) -> Vec<BatchItemOutcome> {
    fn failed(error: SdkError) -> BatchItemOutcome {
        BatchItemOutcome::Failed { error }
    }

    let child_options = || ProviderOptions {
        cancellation: options.cancellation.child_token(),
        ..options.clone()
    };
    let backend = &provider.meta.provider;

    let valid = |id: &str, outcome: BatchItemOutcome| {
        if let BatchItemOutcome::Found { ref food } = outcome
            && (food.identity().provider_id() != provider.meta.id
                || food.identity().external_id() != id)
        {
            return failed(SdkError::new(ErrorCode::Parse));
        }
        outcome
    };
    if provider.meta.capabilities.batch_support() == BatchSupport::Native {
        let max_size = provider
            .meta
            .capabilities
            .max_batch_size
            .unwrap_or(DEFAULT_PAGE_SIZE);
        let mut work = OrderedWork::new(operation.config());
        for (index, chunk) in ids.chunks(max_size.get() as usize).enumerate() {
            work.push(async move {
                let options = child_options();
                let outcomes =
                    match provider_call(operation, provider, &options, |attempt| async move {
                        backend.get_batch(chunk, &attempt).await
                    })
                    .await
                    {
                        Ok(items) => {
                            let expected: BTreeSet<_> = chunk.iter().map(String::as_str).collect();
                            let mut by_id = BTreeMap::new();
                            for item in items {
                                let (id, outcome) = item.into_parts();
                                if expected.contains(id.as_str()) {
                                    by_id
                                        .entry(id)
                                        .and_modify(|outcome| {
                                            *outcome = failed(SdkError::new(ErrorCode::Parse))
                                        })
                                        .or_insert(outcome);
                                }
                            }
                            chunk
                                .iter()
                                .map(|id| {
                                    by_id.remove(id).map_or_else(
                                        || failed(SdkError::new(ErrorCode::Parse)),
                                        |outcome| valid(id, outcome),
                                    )
                                })
                                .collect::<Vec<_>>()
                        }
                        Err(error) => vec![failed(error); chunk.len()],
                    };
                (index, outcomes)
            })
            .await;
        }
        return work.finish().await.into_iter().flatten().collect();
    }
    let mut work = OrderedWork::new(operation.config());
    for (index, id) in ids.iter().enumerate() {
        work.push(async move {
            let options = child_options();
            let result = match provider_call(operation, provider, &options, |attempt| async move {
                backend.get_by_id(id, &attempt).await
            })
            .await
            {
                Ok(Some(food)) => valid(
                    id,
                    BatchItemOutcome::Found {
                        food: Box::new(food),
                    },
                ),
                Ok(None) => BatchItemOutcome::NotFound,
                Err(error) => failed(error),
            };
            (index, result)
        })
        .await;
    }
    work.finish().await
}

#[cfg(test)]
mod cancellation_tests {
    use futures::executor::block_on;

    use super::*;

    #[test]
    fn cancellation_during_the_final_work_poll_wins() {
        for closing in [false, true] {
            let client = OpenFoodClient::new(ClientConfig::default()).unwrap();
            let (operation, _) = client.begin().unwrap();
            let token = CancellationToken::new();
            let result = block_on(cancellable(&operation, &token, async {
                if closing {
                    operation.stopping().cancel();
                } else {
                    token.cancel();
                }
                Ok(())
            }));
            assert_eq!(result.unwrap_err().code(), ErrorCode::Cancelled);
            assert!(token.is_cancelled());
        }
    }
}
