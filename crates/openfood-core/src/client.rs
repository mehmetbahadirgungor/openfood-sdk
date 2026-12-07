use std::{
    collections::BTreeMap,
    mem,
    num::NonZeroUsize,
    sync::{
        Mutex, MutexGuard,
        atomic::{AtomicBool, Ordering},
    },
    time::Duration,
};

use openfood_provider::{
    CancellationToken, HttpRequest, HttpResponse, HttpTransport, HttpTransportRef,
    ProviderCapabilities, ProviderLimits, ProviderRef, async_trait,
};
use openfood_types::{
    ErrorCode, FoodIdentity, InvalidRequestReason, QueryOptions, RankingStrategy, SdkError,
};

use crate::{
    AsyncRankerRef, CacheConfig, LogLevel, ProviderStatus, RankerRef, ResilienceConfig,
    policy::ProviderPolicy, response_cache::ClientCache, transport::default_transport,
};

#[cfg(target_arch = "wasm32")]
use std::cell::OnceCell as InitCell;
#[cfg(target_arch = "wasm32")]
use std::rc::Rc as Shared;
#[cfg(not(target_arch = "wasm32"))]
use std::sync::Arc as Shared;
#[cfg(not(target_arch = "wasm32"))]
use std::sync::OnceLock as InitCell;

/// Default request settings and concurrency bounds for one client.
#[derive(Clone)]
pub struct ClientConfig {
    pub defaults: QueryOptions,
    pub max_concurrent_providers: NonZeroUsize,
    pub transport: Option<HttpTransportRef>,
    pub custom_ranker: Option<RankerRef>,
    pub cache: CacheConfig,
    pub resilience: ResilienceConfig,
    pub log_level: LogLevel,
}

impl Default for ClientConfig {
    fn default() -> Self {
        Self {
            defaults: QueryOptions::default(),
            max_concurrent_providers: NonZeroUsize::new(8).unwrap(),
            transport: None,
            custom_ranker: None,
            cache: CacheConfig::default(),
            resilience: ResilienceConfig::default(),
            log_level: LogLevel::default(),
        }
    }
}

/// Registry settings that apply to one registration. Provider credentials stay on the provider.
#[derive(Clone, Debug)]
pub struct ProviderConfig {
    pub enabled: bool,
    pub priority: Option<i32>,
    pub defaults: QueryOptions,
    pub cache_ttl: Option<Duration>,
    pub resilience: Option<ResilienceConfig>,
}

impl Default for ProviderConfig {
    fn default() -> Self {
        Self {
            enabled: true,
            priority: None,
            defaults: QueryOptions::default(),
            cache_ttl: None,
            resilience: None,
        }
    }
}

impl ProviderConfig {
    fn validate(&self) -> Result<(), SdkError> {
        self.defaults.validate()?;
        if self.defaults.providers.is_some()
            || self.defaults.provider_priorities.is_some()
            || self.defaults.ranking.is_some()
            || self.defaults.deduplicate.is_some()
            || self.defaults.fallback.is_some()
        {
            return Err(SdkError::invalid_request(
                InvalidRequestReason::InvalidProviderDefaults,
            ));
        }
        Ok(())
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ClientLifecycle {
    Created,
    Active,
    Closing,
    Closed,
}

#[derive(Clone, Debug)]
pub struct ProviderInfo {
    pub id: String,
    pub enabled: bool,
    pub priority: i32,
    pub capabilities: ProviderCapabilities,
    pub status: ProviderStatus,
}

pub(crate) struct RegisteredMeta {
    pub(crate) id: String,
    pub(crate) capabilities: ProviderCapabilities,
    pub(crate) defaults: QueryOptions,
    pub(crate) provider: ProviderRef,
    pub(crate) generation: u64,
    pub(crate) cache_ttl: Option<Duration>,
    pub(crate) limits: ProviderLimits,
    pub(crate) policy: Shared<ProviderPolicy>,
    pub(crate) active: AtomicBool,
}

#[derive(Clone)]
pub(crate) struct RegisteredProvider {
    pub(crate) meta: Shared<RegisteredMeta>,
    pub(crate) enabled: bool,
    pub(crate) priority: i32,
}

impl RegisteredProvider {
    fn snapshot(&self) -> ProviderInfo {
        ProviderInfo {
            id: self.meta.id.clone(),
            enabled: self.enabled,
            priority: self.priority,
            capabilities: self.meta.capabilities,
            status: self.meta.policy.status(),
        }
    }
}

struct State {
    lifecycle: ClientLifecycle,
    providers: BTreeMap<String, RegisteredProvider>,
    next_generation: u64,
    in_flight: usize,
    runtime: Option<Shared<ClientRuntime>>,
}

pub(crate) struct ClientRuntime {
    pub(crate) config: ClientConfig,
    pub(crate) async_ranker: Option<AsyncRankerRef>,
    pub(crate) cache: ClientCache,
}

impl State {
    fn ensure_open(&self) -> Result<(), SdkError> {
        match self.lifecycle {
            ClientLifecycle::Created | ClientLifecycle::Active => Ok(()),
            ClientLifecycle::Closing | ClientLifecycle::Closed => {
                Err(SdkError::new(ErrorCode::ClientClosed))
            }
        }
    }

    fn provider_mut(&mut self, id: &str) -> Result<&mut RegisteredProvider, SdkError> {
        self.ensure_open()?;
        self.providers.get_mut(id).ok_or_else(unknown_provider)
    }
}

struct Inner {
    state: Mutex<State>,
    stopping: CancellationToken,
    stopped: CancellationToken,
}

#[derive(Default)]
struct LazyTransport(InitCell<Result<HttpTransportRef, SdkError>>);

#[cfg_attr(not(target_arch = "wasm32"), async_trait)]
#[cfg_attr(target_arch = "wasm32", async_trait(?Send))]
impl HttpTransport for LazyTransport {
    async fn send(
        &self,
        request: HttpRequest,
        cancellation: &CancellationToken,
    ) -> Result<HttpResponse, SdkError> {
        if cancellation.is_cancelled() {
            return Err(SdkError::new(ErrorCode::Cancelled));
        }
        let transport = self
            .0
            .get_or_init(default_transport)
            .as_ref()
            .map_err(|error| *error)?;
        transport.send(request, cancellation).await
    }
}

impl Inner {
    fn state(&self) -> MutexGuard<'_, State> {
        // No user callback or destructor runs while the registry lock is held.
        self.state.lock().expect("client registry lock poisoned")
    }

    fn finish_close_if_idle(&self) {
        if !self.stopping.is_cancelled() {
            return;
        }
        let mut state = self.state();
        if state.lifecycle == ClientLifecycle::Closing && state.in_flight == 0 {
            state.lifecycle = ClientLifecycle::Closed;
            drop(state);
            self.stopped.cancel();
        }
    }
}

/// Cloneable handle to one registry and lifecycle. Build another client for isolated state.
#[derive(Clone)]
pub struct OpenFoodClient {
    inner: Shared<Inner>,
}

impl OpenFoodClient {
    pub fn new(config: ClientConfig) -> Result<Self, SdkError> {
        Self::new_inner(config, None)
    }

    /// Uses the async ranker whenever a request selects custom ranking.
    /// The async ranker takes precedence over `ClientConfig::custom_ranker`.
    pub fn new_with_async_ranker(
        config: ClientConfig,
        ranker: AsyncRankerRef,
    ) -> Result<Self, SdkError> {
        Self::new_inner(config, Some(ranker))
    }

    fn new_inner(
        mut config: ClientConfig,
        async_ranker: Option<AsyncRankerRef>,
    ) -> Result<Self, SdkError> {
        config.defaults.validate()?;
        if config.defaults.ranking == Some(RankingStrategy::Custom)
            && config.custom_ranker.is_none()
            && async_ranker.is_none()
        {
            return Err(SdkError::invalid_request(
                InvalidRequestReason::MissingCustomRanker,
            ));
        }
        if config.transport.is_none() {
            config.transport = Some(Shared::new(LazyTransport::default()));
        }
        Ok(Self {
            inner: Shared::new(Inner {
                state: Mutex::new(State {
                    lifecycle: ClientLifecycle::Created,
                    providers: BTreeMap::new(),
                    next_generation: 0,
                    in_flight: 0,
                    runtime: Some(Shared::new(ClientRuntime {
                        cache: ClientCache::new(config.cache),
                        config,
                        async_ranker,
                    })),
                }),
                stopping: CancellationToken::new(),
                stopped: CancellationToken::new(),
            }),
        })
    }

    pub fn with_providers(
        config: ClientConfig,
        providers: impl IntoIterator<Item = ProviderRef>,
    ) -> Result<Self, SdkError> {
        let client = Self::new(config)?;
        for provider in providers {
            client.register_provider(provider)?;
        }
        Ok(client)
    }

    pub fn lifecycle(&self) -> ClientLifecycle {
        self.inner.state().lifecycle
    }

    pub fn register_provider(&self, provider: ProviderRef) -> Result<(), SdkError> {
        self.register_provider_with_config(provider, ProviderConfig::default())
    }

    pub fn register_provider_with_config(
        &self,
        provider: ProviderRef,
        config: ProviderConfig,
    ) -> Result<(), SdkError> {
        self.inner.state().ensure_open()?;
        config.validate()?;
        let id = provider.id().to_owned();
        FoodIdentity::validate_provider_id(&id)
            .map_err(|_| SdkError::invalid_request(InvalidRequestReason::InvalidProviderId))?;
        let capabilities = provider.capabilities();
        let limits = provider.limits();
        let mut state = self.inner.state();
        state.ensure_open()?;
        if state.providers.contains_key(&id) {
            return Err(SdkError::invalid_request(
                InvalidRequestReason::DuplicateProvider,
            ));
        }
        let generation = state.next_generation;
        state.next_generation = generation
            .checked_add(1)
            .ok_or_else(|| SdkError::new(ErrorCode::InvalidRequest))?;
        let client_config = state
            .runtime
            .as_ref()
            .map(|runtime| &runtime.config)
            .expect("open client holds its configuration");
        let policy = Shared::new(ProviderPolicy::new(
            id.clone(),
            client_config.log_level,
            config.resilience.unwrap_or(client_config.resilience),
            &limits,
        )?);
        let priority = config
            .priority
            .or_else(|| {
                client_config
                    .defaults
                    .provider_priorities
                    .as_ref()
                    .and_then(|items| items.get(&id))
                    .copied()
            })
            .unwrap_or(0);
        state.providers.insert(
            id.clone(),
            RegisteredProvider {
                meta: Shared::new(RegisteredMeta {
                    id,
                    capabilities,
                    defaults: config.defaults,
                    provider,
                    generation,
                    cache_ttl: config.cache_ttl,
                    limits,
                    policy,
                    active: AtomicBool::new(true),
                }),
                enabled: config.enabled,
                priority,
            },
        );
        state.lifecycle = ClientLifecycle::Active;
        Ok(())
    }

    pub fn remove_provider(&self, id: &str) -> Result<ProviderRef, SdkError> {
        let (registration, runtime) = {
            let mut state = self.inner.state();
            state.ensure_open()?;
            (
                state.providers.remove(id).ok_or_else(unknown_provider)?,
                state.runtime.clone(),
            )
        };
        if let Some(runtime) = runtime {
            runtime
                .cache
                .clear_provider(registration.meta.generation, &registration.meta.active);
        } else {
            registration.meta.active.store(false, Ordering::Release);
        }
        Ok(registration.meta.provider.clone())
    }

    /// Invalidate stored responses for this client, including outstanding cache writes.
    pub fn clear_cache(&self) -> Result<(), SdkError> {
        let runtime = {
            let state = self.inner.state();
            state.ensure_open()?;
            state.runtime.clone()
        };
        if let Some(runtime) = runtime {
            runtime.cache.clear();
        }
        Ok(())
    }

    pub fn get_provider(&self, id: &str) -> Option<ProviderInfo> {
        self.inner
            .state()
            .providers
            .get(id)
            .map(RegisteredProvider::snapshot)
    }

    pub fn providers(&self) -> Vec<ProviderInfo> {
        self.inner
            .state()
            .providers
            .values()
            .map(RegisteredProvider::snapshot)
            .collect()
    }

    pub fn enable_provider(&self, id: &str) -> Result<(), SdkError> {
        self.inner.state().provider_mut(id)?.enabled = true;
        Ok(())
    }

    pub fn disable_provider(&self, id: &str) -> Result<(), SdkError> {
        self.inner.state().provider_mut(id)?.enabled = false;
        Ok(())
    }

    pub fn set_provider_priority(&self, id: &str, priority: i32) -> Result<(), SdkError> {
        self.inner.state().provider_mut(id)?.priority = priority;
        Ok(())
    }

    /// Reject new work, cancel active operations, and wait for their owned references to release.
    pub async fn close(&self) {
        let retired = {
            let mut state = self.inner.state();
            if state.ensure_open().is_ok() {
                state.lifecycle = ClientLifecycle::Closing;
                Some((mem::take(&mut state.providers), state.runtime.take()))
            } else {
                None
            }
        };
        if let Some(retired) = retired {
            let _finish_close = FinishClose(&self.inner);
            drop(retired);
        }
        self.inner.stopped.cancelled().await;
    }

    pub(crate) fn begin(
        &self,
    ) -> Result<(Operation, BTreeMap<String, RegisteredProvider>), SdkError> {
        let mut state = self.inner.state();
        state.ensure_open()?;
        state.lifecycle = ClientLifecycle::Active;
        state.in_flight += 1;
        Ok((
            Operation {
                inner: self.inner.clone(),
                runtime: state.runtime.clone(),
            },
            state.providers.clone(),
        ))
    }
}

struct FinishClose<'a>(&'a Inner);

impl Drop for FinishClose<'_> {
    fn drop(&mut self) {
        self.0.stopping.cancel();
        self.0.finish_close_if_idle();
    }
}

pub(crate) struct Operation {
    inner: Shared<Inner>,
    runtime: Option<Shared<ClientRuntime>>,
}

impl Operation {
    pub(crate) fn stopping(&self) -> &CancellationToken {
        &self.inner.stopping
    }

    pub(crate) fn config(&self) -> &ClientConfig {
        &self.runtime().config
    }

    pub(crate) fn runtime(&self) -> &ClientRuntime {
        self.runtime
            .as_deref()
            .expect("active operation holds its configuration")
    }

    /// Linearize the start of a call against removal, replacement, disable, and close.
    pub(crate) fn admit(&self, provider: &RegisteredProvider) -> Result<(), SdkError> {
        let state = self.inner.state();
        state.ensure_open()?;
        let registered = state
            .providers
            .get(&provider.meta.id)
            .filter(|current| current.meta.generation == provider.meta.generation)
            .ok_or_else(unknown_provider)?;
        if !registered.enabled {
            return Err(SdkError::invalid_request(
                InvalidRequestReason::DisabledProvider,
            ));
        }
        Ok(())
    }
}

impl Drop for Operation {
    fn drop(&mut self) {
        let _finish_operation = FinishOperation(&self.inner);
        drop(self.runtime.take());
    }
}

struct FinishOperation<'a>(&'a Inner);

impl Drop for FinishOperation<'_> {
    fn drop(&mut self) {
        self.0.state().in_flight -= 1;
        self.0.finish_close_if_idle();
    }
}

pub(crate) fn unknown_provider() -> SdkError {
    SdkError::invalid_request(InvalidRequestReason::UnknownProvider)
}
