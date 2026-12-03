use std::{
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
    pub(crate) config: ResilienceConfig,
    pub(crate) breaker: CircuitBreaker,
    quotas: Mutex<Quotas>,
    status: Mutex<ProviderStatus>,
    started: Instant,
}

struct Quotas {
    consumer: RateLimiter,
    provider: RateLimiter,
    endpoints: BTreeMap<&'static str, RateLimiter>,
}

impl ProviderPolicy {
    pub(crate) fn new(config: ResilienceConfig, limits: &ProviderLimits) -> Result<Self, SdkError> {
        fn quota(value: RequestQuota) -> Result<RateLimit, SdkError> {
            RateLimit::new(value.max_attempts.get(), value.window)
                .map_err(|_| error(ErrorCode::InvalidRequest))
        }
        let endpoints = limits
            .endpoint_quotas
            .iter()
            .map(|(&id, value)| Ok((id, RateLimiter::new(Some(quota(*value)?)))))
            .collect::<Result<_, SdkError>>()?;
        Ok(Self {
            config,
            breaker: CircuitBreaker::new(config.circuit_breaker()),
            quotas: Mutex::new(Quotas {
                consumer: RateLimiter::new(config.rate_limit()),
                provider: RateLimiter::new(limits.quota.map(quota).transpose()?),
                endpoints,
            }),
            status: Mutex::new(ProviderStatus::Unknown),
            started: Instant::now(),
        })
    }

    pub(crate) fn now(&self) -> Duration {
        self.started.elapsed()
    }

    pub(crate) fn status(&self) -> ProviderStatus {
        *self.status.lock().expect("provider status lock poisoned")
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
        scope: Option<&'static str>,
        network: bool,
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
                let mut limiters = [Some(consumer), Some(provider), endpoint];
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
            sleep(delay, token).await?;
        }
    }

    pub(crate) fn observe_retry_after(&self, scope: Option<&'static str>, failure: &SdkError) {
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
            result = work => result,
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
            let scope = request.quota_scope();
            let mut retries = 0;
            loop {
                self.policy
                    .wait_for_quota(scope, true, &self.budget, cancellation)
                    .await?;
                self.attempted.store(true, Ordering::Relaxed);
                let response = self.inner.send(request.clone(), cancellation).await;
                let retryable = match &response {
                    Ok(response) => transient_status(response),
                    Err(error) => Some(*error),
                };
                if let Some(failure) = retryable {
                    self.policy.observe_retry_after(scope, &failure);
                    if request.is_retry_safe()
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
    let status = response.status().as_u16();
    let code = match status {
        429 => ErrorCode::RateLimit,
        502..=504 => ErrorCode::ProviderUnavailable,
        _ => return None,
    };
    let retry_after = response
        .headers()
        .get("retry-after")
        .and_then(|value| value.to_str().ok())
        .and_then(parse_retry_after);
    Some(SdkError::with_details(
        code,
        ErrorDetails {
            http_status: Some(status),
            retry_after_millis: retry_after.map(millis),
            ..ErrorDetails::default()
        },
    ))
}

fn parse_retry_after(value: &str) -> Option<Duration> {
    let value = value.trim();
    if let Ok(seconds) = value.parse() {
        return Some(Duration::from_secs(seconds));
    }
    let target = httpdate::parse_http_date(value)
        .ok()?
        .duration_since(std::time::UNIX_EPOCH)
        .ok()?;
    let now = web_time::SystemTime::now()
        .duration_since(web_time::UNIX_EPOCH)
        .ok()?;
    Some(target.saturating_sub(now))
}

fn millis(duration: Duration) -> u64 {
    u64::try_from(duration.as_millis()).unwrap_or(u64::MAX)
}

fn error(code: ErrorCode) -> SdkError {
    SdkError::new(code)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn retry_after_accepts_http_dates_and_delta_seconds() {
        assert_eq!(parse_retry_after(" 7 "), Some(Duration::from_secs(7)));
        assert_eq!(
            parse_retry_after(" Thu, 01 Jan 1970 00:00:00 GMT "),
            Some(Duration::ZERO)
        );
        assert_eq!(parse_retry_after("invalid"), None);
    }
}
