use std::{
    collections::BTreeMap,
    mem,
    num::NonZeroUsize,
    sync::{Mutex, MutexGuard},
};

use openfood_provider::{
    CancellationToken, HttpRequest, HttpResponse, HttpTransport, HttpTransportRef,
    ProviderCapabilities, ProviderRef, async_trait,
};
use openfood_types::{
    ErrorCode, FoodIdentity, InvalidRequestReason, QueryOptions, RankingStrategy, SdkError,
};

use crate::{aggregation::RankerRef, transport::default_transport};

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
}

impl Default for ClientConfig {
    fn default() -> Self {
        Self {
            defaults: QueryOptions::default(),
            max_concurrent_providers: NonZeroUsize::new(8).unwrap(),
            transport: None,
            custom_ranker: None,
        }
    }
}

/// Registry settings that apply to one registration. Provider credentials stay on the provider.
#[derive(Clone, Debug)]
pub struct ProviderConfig {
    pub enabled: bool,
    pub priority: Option<i32>,
    pub defaults: QueryOptions,
}

impl Default for ProviderConfig {
    fn default() -> Self {
        Self {
            enabled: true,
            priority: None,
            defaults: QueryOptions::default(),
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
}

#[derive(Clone)]
pub(crate) struct RegisteredProvider {
    pub(crate) info: ProviderInfo,
    pub(crate) defaults: QueryOptions,
    pub(crate) provider: ProviderRef,
    pub(crate) generation: u64,
}

struct State {
    lifecycle: ClientLifecycle,
    providers: BTreeMap<String, RegisteredProvider>,
    next_generation: u64,
    in_flight: usize,
    config: Option<Shared<ClientConfig>>,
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
    pub fn new(mut config: ClientConfig) -> Result<Self, SdkError> {
        config.defaults.validate()?;
        if config.defaults.ranking == Some(RankingStrategy::Custom)
            && config.custom_ranker.is_none()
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
                    config: Some(Shared::new(config)),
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
            .config
            .as_ref()
            .expect("open client holds its configuration");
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
                info: ProviderInfo {
                    id,
                    enabled: config.enabled,
                    priority,
                    capabilities,
                },
                defaults: config.defaults,
                provider,
                generation,
            },
        );
        state.lifecycle = ClientLifecycle::Active;
        Ok(())
    }

    pub fn remove_provider(&self, id: &str) -> Result<ProviderRef, SdkError> {
        let registration = {
            let mut state = self.inner.state();
            state.ensure_open()?;
            state.providers.remove(id).ok_or_else(unknown_provider)?
        };
        Ok(registration.provider)
    }

    pub fn get_provider(&self, id: &str) -> Option<ProviderInfo> {
        self.inner
            .state()
            .providers
            .get(id)
            .map(|registration| registration.info.clone())
    }

    pub fn providers(&self) -> Vec<ProviderInfo> {
        self.inner
            .state()
            .providers
            .values()
            .map(|registration| registration.info.clone())
            .collect()
    }

    pub fn enable_provider(&self, id: &str) -> Result<(), SdkError> {
        self.inner.state().provider_mut(id)?.info.enabled = true;
        Ok(())
    }

    pub fn disable_provider(&self, id: &str) -> Result<(), SdkError> {
        self.inner.state().provider_mut(id)?.info.enabled = false;
        Ok(())
    }

    pub fn set_provider_priority(&self, id: &str, priority: i32) -> Result<(), SdkError> {
        self.inner.state().provider_mut(id)?.info.priority = priority;
        Ok(())
    }

    /// Reject new work, cancel active operations, and wait for their owned references to release.
    pub async fn close(&self) {
        let retired = {
            let mut state = self.inner.state();
            if state.ensure_open().is_ok() {
                state.lifecycle = ClientLifecycle::Closing;
                Some((mem::take(&mut state.providers), state.config.take()))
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
                config: state.config.clone(),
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
    config: Option<Shared<ClientConfig>>,
}

impl Operation {
    pub(crate) fn stopping(&self) -> &CancellationToken {
        &self.inner.stopping
    }

    pub(crate) fn config(&self) -> &ClientConfig {
        self.config
            .as_deref()
            .expect("active operation holds its configuration")
    }

    /// Linearize the start of a call against removal, replacement, disable, and close.
    pub(crate) fn admit(&self, provider: &RegisteredProvider) -> Result<(), SdkError> {
        let state = self.inner.state();
        state.ensure_open()?;
        let registered = state
            .providers
            .get(&provider.info.id)
            .filter(|current| current.generation == provider.generation)
            .ok_or_else(unknown_provider)?;
        if !registered.info.enabled {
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
        drop(self.config.take());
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
