use std::{
    borrow::Cow,
    collections::BTreeMap,
    future::Future,
    sync::{
        Mutex,
        atomic::{AtomicBool, Ordering},
    },
    time::Duration,
};

use futures::{FutureExt, pin_mut, select_biased};
use futures_timer::Delay;
use openfood_provider::{
    CancellationToken, HttpRequest, HttpResponse, HttpTransport, HttpTransportRef, ProviderLimits,
    RequestQuota, async_trait,
};
use openfood_types::{ErrorCode, ErrorDetails, SdkError};
use web_time::Instant;

use crate::resilience::{
    CircuitBreaker, CircuitRejection, RateLimit, RateLimiter, ResilienceConfig, RetryDecision,
    upstream_retry_after,
};

#[cfg(target_arch = "wasm32")]
pub(crate) use std::rc::Rc as Shared;
#[cfg(not(target_arch = "wasm32"))]
pub(crate) use std::sync::Arc as Shared;

#[derive(Clone, Copy, Debug, Default, Eq, Ord, PartialEq, PartialOrd)]
pub enum LogLevel {
    None,
    Error,
    #[default]
    Warning,
    Info,
    Debug,
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub enum ProviderStatus {
    #[default]
    Unknown,
    Available,
    Unavailable,
    RateLimited,
}

pub(crate) struct ProviderPolicy {
    pub(crate) provider_id: String,
    pub(crate) log_level: LogLevel,
    pub(crate) config: ResilienceConfig,
    pub(crate) breaker: CircuitBreaker,
    quotas: Mutex<Quotas>,
    status: Mutex<ProviderStatus>,
    started: Instant,
    remaining_quota_window: Option<Duration>,
}

struct Quotas {
    consumer: RateLimiter,
    provider: RateLimiter,
    endpoints: BTreeMap<Cow<'static, str>, RateLimiter>,
}

impl ProviderPolicy {
    pub(crate) fn new(
        provider_id: impl Into<String>,
        log_level: LogLevel,
        config: ResilienceConfig,
        limits: &ProviderLimits,
    ) -> Result<Self, SdkError> {
        fn quota(value: RequestQuota) -> Result<RateLimit, SdkError> {
            RateLimit::new(value.max_attempts.get(), value.window)
                .map_err(|_| error(ErrorCode::InvalidRequest))
        }
        let endpoints = limits
            .endpoint_quotas
            .iter()
            .map(|(id, value)| Ok((id.clone(), RateLimiter::new(Some(quota(*value)?)))))
            .collect::<Result<_, SdkError>>()?;
        Ok(Self {
            provider_id: provider_id.into(),
            log_level,
            config,
            breaker: CircuitBreaker::new(config.circuit_breaker()),
            quotas: Mutex::new(Quotas {
                consumer: RateLimiter::new(config.rate_limit()),
                provider: RateLimiter::new(limits.quota.map(quota).transpose()?),
                endpoints,
            }),
            status: Mutex::new(ProviderStatus::Unknown),
            started: Instant::now(),
            remaining_quota_window: limits.remaining_quota_window,
        })
    }

    pub(crate) fn now(&self) -> Duration {
        self.started.elapsed()
    }

    pub(crate) fn status(&self) -> ProviderStatus {
        *self.status.lock().expect("provider status lock poisoned")
    }

    pub(crate) fn report_transition(&self, transition: crate::resilience::CircuitTransition) {
        use crate::resilience::CircuitTransition::*;
        match transition {
            Opened if self.log_level >= LogLevel::Warning => {
                tracing::warn!(
                    provider = self.provider_id.as_str(),
                    "provider circuit opened"
                );
            }
            HalfOpen if self.log_level >= LogLevel::Debug => {
                tracing::debug!(
                    provider = self.provider_id.as_str(),
                    "probing half-open provider circuit"
                );
            }
            Closed if self.log_level >= LogLevel::Info => {
                tracing::info!(
                    provider = self.provider_id.as_str(),
                    "provider circuit closed"
                );
            }
            _ => {}
        }
    }

    pub(crate) fn report(&self, result: Option<&SdkError>, level: LogLevel, provider: &str) {
        let status = match result.map(SdkError::code) {
            None => Some(ProviderStatus::Available),
            Some(ErrorCode::Network | ErrorCode::ProviderUnavailable | ErrorCode::Timeout) => {
                Some(ProviderStatus::Unavailable)
            }
            Some(ErrorCode::RateLimit) => Some(ProviderStatus::RateLimited),
            _ => None,
        };
        if let Some(status) = status {
            *self.status.lock().expect("provider status lock poisoned") = status;
        }
        if let Some(failed) = result {
            if level >= LogLevel::Error
                && matches!(failed.code(), ErrorCode::Authentication | ErrorCode::Parse)
            {
                tracing::error!(
                    provider,
                    code = failed.code().as_str(),
                    "food provider response could not be used"
                );
            } else if level >= LogLevel::Warning && failed.code() != ErrorCode::Cancelled {
                tracing::warn!(
                    provider,
                    code = failed.code().as_str(),
                    "food provider call failed"
                );
            }
        } else if level >= LogLevel::Info {
            tracing::info!(provider, "food provider call completed");
        }
    }

    pub(crate) async fn wait_for_quota(
        &self,
        scope: Option<&str>,
        network: bool,
        skip_base: bool,
        budget: &Budget,
        token: &CancellationToken,
    ) -> Result<(), SdkError> {
        loop {
            if token.is_cancelled() {
                return Err(error(ErrorCode::Cancelled));
            }
            let delay = {
                let mut quotas = self.quotas.lock().expect("quota lock poisoned");
                let Quotas {
                    consumer,
                    provider,
                    endpoints,
                } = &mut *quotas;
                let has_endpoints = !endpoints.is_empty();
                let endpoint = scope.and_then(|scope| endpoints.get_mut(scope));
                if network && endpoint.is_none() && has_endpoints {
                    return Err(error(ErrorCode::InvalidRequest));
                }
                let now = self.now();
                let mut limiters = if skip_base {
                    [None, None, endpoint]
                } else {
                    [Some(consumer), Some(provider), endpoint]
                };
                let delay = limiters
                    .iter_mut()
                    .flatten()
                    .filter_map(|limiter| limiter.delay(now))
                    .max();
                if delay.is_none() {
                    for limiter in limiters.into_iter().flatten() {
                        limiter.acquire(now);
                    }
                }
                delay
            };
            let Some(delay) = delay else {
                return Ok(());
            };
            if delay >= budget.remaining() {
                return Err(SdkError::with_details(
                    ErrorCode::RateLimit,
                    ErrorDetails {
                        retry_after_millis: Some(millis(delay)),
                        ..ErrorDetails::default()
                    },
                ));
            }
            if self.log_level >= LogLevel::Debug {
                tracing::debug!(
                    provider = self.provider_id.as_str(),
                    "waiting for food provider quota"
                );
            }
            sleep(delay, token).await?;
        }
    }

    pub(crate) fn observe_retry_after(&self, scope: Option<&str>, failure: &SdkError) {
        if let Some(delay) = upstream_retry_after(failure) {
            let now = self.now();
            let mut quotas = self.quotas.lock().expect("quota lock poisoned");
            if let Some(endpoint) = scope.and_then(|scope| quotas.endpoints.get_mut(scope)) {
                endpoint.defer_for(now, delay);
            } else {
                quotas.provider.defer_for(now, delay);
            }
        }
    }

    fn observe_remaining_quota(&self, scope: Option<&str>, response: &HttpResponse) {
        if let Some(window) = self.remaining_quota_window
            && response
                .headers()
                .get("x-ratelimit-remaining")
                .and_then(|value| value.to_str().ok())
                .and_then(|value| value.trim().parse::<u64>().ok())
                == Some(0)
        {
            let now = self.now();
            let delay = response.retry_after().unwrap_or(window);
            let mut quotas = self.quotas.lock().expect("quota lock poisoned");
            if let Some(endpoint) = scope.and_then(|scope| quotas.endpoints.get_mut(scope)) {
                endpoint.defer_for(now, delay);
            } else {
                quotas.provider.defer_for(now, delay);
            }
        }
    }
}

pub(crate) fn circuit_error(rejection: CircuitRejection) -> SdkError {
    let retry_after_millis = match rejection {
        CircuitRejection::Open { retry_after } => Some(millis(retry_after)),
        CircuitRejection::HalfOpen => None,
    };
    SdkError::with_details(
        ErrorCode::ProviderUnavailable,
        ErrorDetails {
            retry_after_millis,
            ..ErrorDetails::default()
        },
    )
}

pub(crate) struct Budget {
    start: Instant,
    timeout: Duration,
}

impl Budget {
    pub(crate) fn new(timeout: Duration) -> Self {
        Self {
            start: Instant::now(),
            timeout,
        }
    }

    fn remaining(&self) -> Duration {
        self.timeout.saturating_sub(self.start.elapsed())
    }

    pub(crate) async fn run<T>(
        &self,
        token: &CancellationToken,
        work: impl Future<Output = Result<T, SdkError>>,
    ) -> Result<T, SdkError> {
        let remaining = self.remaining();
        if token.is_cancelled() {
            return Err(error(ErrorCode::Cancelled));
        }
        if remaining.is_zero() {
            return Err(error(ErrorCode::Timeout));
        }
        let timer = Delay::new(remaining.max(Duration::from_millis(1))).fuse();
        let cancel = token.cancelled().fuse();
        let work = work.fuse();
        pin_mut!(timer, cancel, work);
        select_biased! {
            () = cancel => Err(error(ErrorCode::Cancelled)),
            () = timer => Err(error(ErrorCode::Timeout)),
            result = work => {
                if token.is_cancelled() {
                    return Err(error(ErrorCode::Cancelled));
                }
                result
            }
        }
    }

    pub(crate) async fn retry(
        &self,
        policy: &ProviderPolicy,
        failure: &SdkError,
        retries: &mut u32,
        token: &CancellationToken,
    ) -> Result<bool, SdkError> {
        match policy
            .config
            .retry()
            .decision(failure, *retries, self.remaining())
        {
            RetryDecision::Stop => Ok(false),
            RetryDecision::Retry { after, .. } => {
                if policy.log_level >= LogLevel::Debug {
                    tracing::debug!(
                        provider = policy.provider_id.as_str(),
                        code = failure.code().as_str(),
                        attempt = *retries + 1,
                        "retrying food provider call"
                    );
                }
                sleep(after, token).await?;
                *retries += 1;
                Ok(true)
            }
        }
    }
}

async fn sleep(duration: Duration, token: &CancellationToken) -> Result<(), SdkError> {
    token
        .run_until_cancelled(Delay::new(duration.max(Duration::from_millis(1))))
        .await
        .ok_or_else(|| error(ErrorCode::Cancelled))
}

pub(crate) struct PolicyTransport {
    pub(crate) inner: HttpTransportRef,
    pub(crate) policy: Shared<ProviderPolicy>,
    pub(crate) attempted: Shared<AtomicBool>,
    pub(crate) precharged: Shared<AtomicBool>,
    pub(crate) budget: Shared<Budget>,
    pub(crate) lifetime: CancellationToken,
}

#[cfg_attr(not(target_arch = "wasm32"), async_trait)]
#[cfg_attr(target_arch = "wasm32", async_trait(?Send))]
impl HttpTransport for PolicyTransport {
    async fn send(
        &self,
        request: HttpRequest,
        cancellation: &CancellationToken,
    ) -> Result<HttpResponse, SdkError> {
        let work = self.budget.run(cancellation, async {
            let scope = request.quota_scope().map(str::to_owned);
            let can_retry = request.is_retry_safe();
            let max_retries = self.policy.config.retry().max_retries();
            let mut request = Some(request);
            let mut retries = 0;
            loop {
                let skip_base = self.precharged.swap(false, Ordering::AcqRel);
                self.policy
                    .wait_for_quota(
                        scope.as_deref(),
                        true,
                        skip_base,
                        &self.budget,
                        cancellation,
                    )
                    .await?;
                self.attempted.store(true, Ordering::Relaxed);
                let outgoing = if can_retry && retries < max_retries {
                    request.as_ref().expect("request live").clone()
                } else {
                    request.take().expect("request live")
                };
                let response = self.inner.send(outgoing, cancellation).await;
                let retryable = match &response {
                    Ok(response) => {
                        self.policy
                            .observe_remaining_quota(scope.as_deref(), response);
                        transient_status(response)
                    }
                    Err(error) => Some(*error),
                };
                if let Some(failure) = retryable {
                    self.policy.observe_retry_after(scope.as_deref(), &failure);
                    if can_retry
                        && request.is_some()
                        && self
                            .budget
                            .retry(&self.policy, &failure, &mut retries, cancellation)
                            .await?
                    {
                        continue;
                    }
                }
                return response;
            }
        });
        self.lifetime
            .run_until_cancelled(work)
            .await
            .ok_or_else(|| error(ErrorCode::Cancelled))?
    }
}

fn transient_status(response: &HttpResponse) -> Option<SdkError> {
    match response.status().as_u16() {
        408 | 429 | 500 | 502..=504 => response.status_error(),
        _ => None,
    }
}

fn millis(duration: Duration) -> u64 {
    u64::try_from(duration.as_millis()).unwrap_or(u64::MAX)
}

fn error(code: ErrorCode) -> SdkError {
    SdkError::new(code)
}
