//! Resilience policies driven by caller-supplied monotonic timestamps.

use std::{
    collections::VecDeque,
    fmt,
    num::NonZeroU32,
    sync::{Mutex, MutexGuard},
    time::Duration,
};

use openfood_types::{ErrorCode, SdkError};

/// An invalid client or provider resilience setting.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
#[non_exhaustive]
pub enum ResilienceConfigError {
    ZeroTimeout,
    TimeoutTooLarge,
    ZeroInitialBackoff,
    BackoffCapBelowInitial,
    ZeroFailureThreshold,
    ZeroCooldown,
    ZeroAttemptLimit,
    ZeroRateWindow,
}

impl fmt::Display for ResilienceConfigError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        let message = match self {
            Self::ZeroTimeout => "the request timeout must be positive",
            Self::TimeoutTooLarge => "the request timeout must be at most 24 hours",
            Self::ZeroInitialBackoff => "retry backoff must be positive when retries are enabled",
            Self::BackoffCapBelowInitial => {
                "the maximum retry backoff is below the initial backoff"
            }
            Self::ZeroFailureThreshold => "the circuit breaker failure threshold must be positive",
            Self::ZeroCooldown => "the circuit breaker cooldown must be positive",
            Self::ZeroAttemptLimit => "the rate limit attempt count must be positive",
            Self::ZeroRateWindow => "the rate limit window must be positive",
        };
        formatter.write_str(message)
    }
}

impl std::error::Error for ResilienceConfigError {}

/// Timeout, retry, circuit breaker, and optional quota settings for a provider.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct ResilienceConfig {
    timeout: Duration,
    retry: RetryConfig,
    circuit_breaker: CircuitBreakerConfig,
    rate_limit: Option<RateLimit>,
}

impl ResilienceConfig {
    pub fn new(
        timeout: Duration,
        retry: RetryConfig,
        circuit_breaker: CircuitBreakerConfig,
        rate_limit: Option<RateLimit>,
    ) -> Result<Self, ResilienceConfigError> {
        if timeout.is_zero() {
            return Err(ResilienceConfigError::ZeroTimeout);
        }
        if timeout > Duration::from_secs(24 * 60 * 60) {
            return Err(ResilienceConfigError::TimeoutTooLarge);
        }
        Ok(Self {
            timeout,
            retry,
            circuit_breaker,
            rate_limit,
        })
    }

    pub const fn timeout(self) -> Duration {
        self.timeout
    }

    pub const fn retry(self) -> RetryConfig {
        self.retry
    }

    pub const fn circuit_breaker(self) -> CircuitBreakerConfig {
        self.circuit_breaker
    }

    pub const fn rate_limit(self) -> Option<RateLimit> {
        self.rate_limit
    }
}

impl Default for ResilienceConfig {
    fn default() -> Self {
        Self {
            timeout: Duration::from_secs(15),
            retry: RetryConfig::default(),
            circuit_breaker: CircuitBreakerConfig::default(),
            rate_limit: None,
        }
    }
}

/// An exponential retry schedule for transient errors.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct RetryConfig {
    max_retries: u32,
    initial_backoff: Duration,
    max_backoff: Duration,
}

impl RetryConfig {
    pub fn new(
        max_retries: u32,
        initial_backoff: Duration,
        max_backoff: Duration,
    ) -> Result<Self, ResilienceConfigError> {
        if max_retries > 0 && initial_backoff.is_zero() {
            return Err(ResilienceConfigError::ZeroInitialBackoff);
        }
        if max_backoff < initial_backoff {
            return Err(ResilienceConfigError::BackoffCapBelowInitial);
        }
        Ok(Self {
            max_retries,
            initial_backoff,
            max_backoff,
        })
    }

    pub const fn disabled() -> Self {
        Self {
            max_retries: 0,
            initial_backoff: Duration::ZERO,
            max_backoff: Duration::ZERO,
        }
    }

    pub const fn max_retries(self) -> u32 {
        self.max_retries
    }

    pub const fn initial_backoff(self) -> Duration {
        self.initial_backoff
    }

    pub const fn max_backoff(self) -> Duration {
        self.max_backoff
    }

    /// Decide after a failed attempt. Pass zero retries for the initial attempt,
    /// and the time remaining in the caller's operation budget.
    pub fn decision(
        self,
        error: &SdkError,
        retries_done: u32,
        remaining: Duration,
    ) -> RetryDecision {
        let Some(reason) = RetryReason::from_error(error) else {
            return RetryDecision::Stop;
        };
        if retries_done >= self.max_retries {
            return RetryDecision::Stop;
        }
        let backoff = self.backoff(retries_done);
        let upstream = upstream_retry_after(error).unwrap_or_default();
        let after = backoff.max(upstream);
        if after >= remaining {
            return RetryDecision::Stop;
        }
        RetryDecision::Retry { after, reason }
    }

    fn backoff(self, retries_done: u32) -> Duration {
        const NANOS_PER_SECOND: u128 = Duration::from_secs(1).as_nanos();
        let nanos = 1_u128
            .checked_shl(retries_done)
            .and_then(|factor| self.initial_backoff.as_nanos().checked_mul(factor))
            .unwrap_or(u128::MAX)
            .min(self.max_backoff.as_nanos());
        Duration::new(
            (nanos / NANOS_PER_SECOND) as u64,
            (nanos % NANOS_PER_SECOND) as u32,
        )
    }
}

impl Default for RetryConfig {
    fn default() -> Self {
        Self {
            max_retries: 2,
            initial_backoff: Duration::from_millis(200),
            max_backoff: Duration::from_secs(2),
        }
    }
}

/// The transient condition permitting another attempt.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
#[non_exhaustive]
pub enum RetryReason {
    Network,
    Timeout,
    RateLimit,
    ProviderUnavailable,
}

impl RetryReason {
    const fn from_error(error: &SdkError) -> Option<Self> {
        match error.code() {
            ErrorCode::Network => Some(Self::Network),
            ErrorCode::Timeout => Some(Self::Timeout),
            ErrorCode::RateLimit => Some(Self::RateLimit),
            ErrorCode::ProviderUnavailable => Some(Self::ProviderUnavailable),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum RetryDecision {
    Stop,
    Retry {
        after: Duration,
        reason: RetryReason,
    },
}

pub(crate) fn upstream_retry_after(error: &SdkError) -> Option<Duration> {
    error
        .details()
        .retry_after_millis
        .map(Duration::from_millis)
}

/// A bound on SDK attempts over a sliding time window.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct RateLimit {
    max_attempts: NonZeroU32,
    window: Duration,
}

impl RateLimit {
    pub fn new(max_attempts: u32, window: Duration) -> Result<Self, ResilienceConfigError> {
        let max_attempts =
            NonZeroU32::new(max_attempts).ok_or(ResilienceConfigError::ZeroAttemptLimit)?;
        if window.is_zero() {
            return Err(ResilienceConfigError::ZeroRateWindow);
        }
        Ok(Self {
            max_attempts,
            window,
        })
    }

    pub const fn max_attempts(self) -> u32 {
        self.max_attempts.get()
    }

    pub const fn window(self) -> Duration {
        self.window
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub(crate) enum RateDecision {
    Granted,
    Delay(Duration),
}

pub(crate) struct RateLimiter {
    limit: Option<RateLimit>,
    attempts: VecDeque<Duration>,
    latest: Duration,
    deferred: (Duration, Duration),
}

impl RateLimiter {
    pub(crate) fn new(limit: Option<RateLimit>) -> Self {
        Self {
            limit,
            attempts: VecDeque::new(),
            latest: Duration::ZERO,
            deferred: (Duration::ZERO, Duration::ZERO),
        }
    }

    /// Reserve one physical attempt or report how long to wait before asking again.
    pub(crate) fn acquire(&mut self, now: Duration) -> RateDecision {
        if let Some(delay) = self.delay(now) {
            return RateDecision::Delay(delay);
        }
        if self.limit.is_some() {
            self.attempts.push_back(self.latest);
        }
        RateDecision::Granted
    }

    /// Check the wait without spending an attempt.
    pub(crate) fn delay(&mut self, now: Duration) -> Option<Duration> {
        self.latest = self.latest.max(now);
        let now = self.latest;
        let upstream = self.upstream_delay(now);
        let mut delay = upstream;
        if let Some(limit) = self.limit {
            while self
                .attempts
                .front()
                .is_some_and(|start| now - *start >= limit.window)
            {
                self.attempts.pop_front();
            }
            if self.attempts.len() >= limit.max_attempts.get() as usize {
                let elapsed = now - self.attempts[0];
                delay = (limit.window - elapsed).max(upstream);
            }
        }
        (!delay.is_zero()).then_some(delay)
    }

    /// Delay subsequent attempts for an upstream Retry-After notice.
    pub(crate) fn defer_for(&mut self, now: Duration, delay: Duration) {
        self.latest = self.latest.max(now);
        let delay = delay
            .min(openfood_provider::MAX_RETRY_AFTER)
            .max(self.upstream_delay(self.latest));
        self.deferred = (self.latest, delay);
    }

    fn upstream_delay(&self, now: Duration) -> Duration {
        let (start, delay) = self.deferred;
        delay.saturating_sub(now - start)
    }
}

/// Consecutive health failures required to suspend this provider and its cooldown.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct CircuitBreakerConfig {
    failure_threshold: NonZeroU32,
    cooldown: Duration,
}

impl CircuitBreakerConfig {
    pub fn new(failure_threshold: u32, cooldown: Duration) -> Result<Self, ResilienceConfigError> {
        let failure_threshold = NonZeroU32::new(failure_threshold)
            .ok_or(ResilienceConfigError::ZeroFailureThreshold)?;
        if cooldown.is_zero() {
            return Err(ResilienceConfigError::ZeroCooldown);
        }
        Ok(Self {
            failure_threshold,
            cooldown,
        })
    }

    pub const fn failure_threshold(self) -> u32 {
        self.failure_threshold.get()
    }

    pub const fn cooldown(self) -> Duration {
        self.cooldown
    }
}

impl Default for CircuitBreakerConfig {
    fn default() -> Self {
        Self {
            failure_threshold: NonZeroU32::new(5).unwrap(),
            cooldown: Duration::from_secs(30),
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub(crate) enum CircuitRejection {
    Open { retry_after: Duration },
    HalfOpen,
}

pub(crate) struct CircuitBreaker {
    config: CircuitBreakerConfig,
    state: Mutex<CircuitState>,
}

struct CircuitState {
    status: CircuitStatus,
    generation: u64,
    latest: Duration,
}

#[derive(Clone, Copy)]
enum CircuitStatus {
    Closed { failures: u32 },
    Open { opened_at: Duration },
    HalfOpen { opened_at: Duration },
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub(crate) enum CircuitTransition {
    Opened,
    HalfOpen,
    Closed,
}

impl CircuitBreaker {
    pub(crate) fn new(config: CircuitBreakerConfig) -> Self {
        Self {
            config,
            state: Mutex::new(CircuitState {
                status: CircuitStatus::Closed { failures: 0 },
                generation: 0,
                latest: Duration::ZERO,
            }),
        }
    }

    pub(crate) fn admit(&self, now: Duration) -> Result<CircuitPermit<'_>, CircuitRejection> {
        let mut state = self.state();
        state.latest = state.latest.max(now);
        let probe = match state.status {
            CircuitStatus::Closed { .. } => false,
            CircuitStatus::Open { opened_at } => {
                let retry_after = self
                    .config
                    .cooldown
                    .saturating_sub(state.latest - opened_at);
                if !retry_after.is_zero() {
                    return Err(CircuitRejection::Open { retry_after });
                }
                state.status = CircuitStatus::HalfOpen { opened_at };
                true
            }
            CircuitStatus::HalfOpen { .. } => return Err(CircuitRejection::HalfOpen),
        };
        Ok(CircuitPermit {
            breaker: self,
            generation: state.generation,
            active_probe: probe,
        })
    }

    fn finish(
        &self,
        generation: u64,
        now: Duration,
        outcome: CircuitOutcome,
    ) -> Option<CircuitTransition> {
        let mut state = self.state();
        if state.generation != generation {
            // Completions admitted before the circuit opened cannot affect subsequent probes.
            return None;
        }
        state.latest = state.latest.max(now);
        match (state.status, outcome) {
            (CircuitStatus::Closed { failures }, CircuitOutcome::Failed) => {
                let failures = failures + 1;
                if failures >= self.config.failure_threshold.get() {
                    state.generation = state.generation.wrapping_add(1);
                    state.status = CircuitStatus::Open {
                        opened_at: state.latest,
                    };
                    Some(CircuitTransition::Opened)
                } else {
                    state.status = CircuitStatus::Closed { failures };
                    None
                }
            }
            (CircuitStatus::Closed { .. }, CircuitOutcome::Healthy) => {
                state.status = CircuitStatus::Closed { failures: 0 };
                None
            }
            (CircuitStatus::HalfOpen { .. }, CircuitOutcome::Failed) => {
                state.generation = state.generation.wrapping_add(1);
                state.status = CircuitStatus::Open {
                    opened_at: state.latest,
                };
                Some(CircuitTransition::Opened)
            }
            (CircuitStatus::HalfOpen { .. }, CircuitOutcome::Healthy) => {
                state.generation = state.generation.wrapping_add(1);
                state.status = CircuitStatus::Closed { failures: 0 };
                Some(CircuitTransition::Closed)
            }
            (CircuitStatus::HalfOpen { opened_at }, CircuitOutcome::Abandoned) => {
                state.status = CircuitStatus::Open { opened_at };
                None
            }
            _ => None,
        }
    }

    fn state(&self) -> MutexGuard<'_, CircuitState> {
        self.state.lock().expect("circuit breaker lock poisoned")
    }
}

#[must_use]
pub(crate) struct CircuitPermit<'a> {
    breaker: &'a CircuitBreaker,
    generation: u64,
    active_probe: bool,
}

impl CircuitPermit<'_> {
    pub(crate) fn is_probe(&self) -> bool {
        self.active_probe
    }

    pub(crate) fn abandon(mut self, now: Duration) {
        self.active_probe = false;
        self.breaker
            .finish(self.generation, now, CircuitOutcome::Abandoned);
    }

    /// Record a completed attempt. Only healthy responses close a half-open circuit;
    /// cancellation and non-availability errors leave the prior health state intact.
    pub(crate) fn complete(
        mut self,
        now: Duration,
        error: Option<&SdkError>,
    ) -> Option<CircuitTransition> {
        self.active_probe = false;
        let outcome = match error.map(SdkError::code) {
            None => CircuitOutcome::Healthy,
            Some(ErrorCode::Network | ErrorCode::Timeout | ErrorCode::ProviderUnavailable) => {
                CircuitOutcome::Failed
            }
            Some(_) => CircuitOutcome::Abandoned,
        };
        self.breaker.finish(self.generation, now, outcome)
    }
}

impl Drop for CircuitPermit<'_> {
    fn drop(&mut self) {
        if self.active_probe {
            self.breaker
                .finish(self.generation, Duration::ZERO, CircuitOutcome::Abandoned);
        }
    }
}

enum CircuitOutcome {
    Healthy,
    Failed,
    Abandoned,
}

#[cfg(test)]
mod tests {
    use super::*;
    use openfood_types::ErrorDetails;

    fn seconds(value: u64) -> Duration {
        Duration::from_secs(value)
    }

    fn synth_error(code: ErrorCode, hint: Duration) -> SdkError {
        SdkError::with_details(
            code,
            ErrorDetails {
                retry_after_millis: Some(hint.as_millis().try_into().unwrap()),
                ..ErrorDetails::default()
            },
        )
    }

    #[test]
    fn validates_options_and_exposes_provisional_defaults() {
        let default = ResilienceConfig::default();
        assert_eq!(default.timeout(), seconds(15));
        assert_eq!(default.rate_limit(), None);
        assert_eq!(default.retry().max_retries(), 2);
        assert_eq!(
            default.retry().initial_backoff(),
            Duration::from_millis(200)
        );
        assert_eq!(default.retry().max_backoff(), seconds(2));
        assert_eq!(default.circuit_breaker().failure_threshold(), 5);
        assert_eq!(default.circuit_breaker().cooldown(), seconds(30));
        let quota = RateLimit::new(15, seconds(60)).unwrap();
        assert_eq!(quota.max_attempts(), 15);
        assert_eq!(quota.window(), seconds(60));
        let circuit = CircuitBreakerConfig::new(2, seconds(10)).unwrap();
        let retry = RetryConfig::new(1, seconds(1), seconds(8)).unwrap();
        let custom = ResilienceConfig::new(seconds(20), retry, circuit, Some(quota)).unwrap();
        assert_eq!(custom.timeout(), seconds(20));
        assert_eq!(custom.retry(), retry);
        assert_eq!(custom.circuit_breaker(), circuit);
        assert_eq!(custom.rate_limit(), Some(quota));

        let errors = [
            (
                ResilienceConfig::new(Duration::ZERO, retry, circuit, None).unwrap_err(),
                ResilienceConfigError::ZeroTimeout,
            ),
            (
                RetryConfig::new(1, Duration::ZERO, seconds(1)).unwrap_err(),
                ResilienceConfigError::ZeroInitialBackoff,
            ),
            (
                RetryConfig::new(3, seconds(2), seconds(1)).unwrap_err(),
                ResilienceConfigError::BackoffCapBelowInitial,
            ),
            (
                CircuitBreakerConfig::new(0, seconds(1)).unwrap_err(),
                ResilienceConfigError::ZeroFailureThreshold,
            ),
            (
                CircuitBreakerConfig::new(1, Duration::ZERO).unwrap_err(),
                ResilienceConfigError::ZeroCooldown,
            ),
            (
                RateLimit::new(0, seconds(1)).unwrap_err(),
                ResilienceConfigError::ZeroAttemptLimit,
            ),
            (
                RateLimit::new(1, Duration::ZERO).unwrap_err(),
                ResilienceConfigError::ZeroRateWindow,
            ),
        ];
        for (actual, expected) in errors {
            assert_eq!(actual, expected);
            assert!(!actual.to_string().is_empty());
        }
    }

    #[test]
    fn retries_only_eligible_errors_with_a_bounded_schedule() {
        let retry = RetryConfig::new(5, seconds(1), seconds(3)).unwrap();
        for (code, reason) in [
            (ErrorCode::Network, RetryReason::Network),
            (ErrorCode::Timeout, RetryReason::Timeout),
            (ErrorCode::RateLimit, RetryReason::RateLimit),
            (
                ErrorCode::ProviderUnavailable,
                RetryReason::ProviderUnavailable,
            ),
        ] {
            let error = SdkError::new(code);
            for (used, after) in [seconds(1), seconds(2), seconds(3), seconds(3), seconds(3)]
                .into_iter()
                .enumerate()
            {
                assert_eq!(
                    retry.decision(&error, used as u32, seconds(20)),
                    RetryDecision::Retry { after, reason }
                );
            }
            assert_eq!(retry.decision(&error, 5, seconds(20)), RetryDecision::Stop);
            assert_eq!(
                RetryConfig::disabled().decision(&error, 0, seconds(20)),
                RetryDecision::Stop
            );
        }
        for permanent in [
            ErrorCode::Authentication,
            ErrorCode::InvalidRequest,
            ErrorCode::UnsupportedOperation,
            ErrorCode::Parse,
            ErrorCode::Cancelled,
            ErrorCode::ClientClosed,
        ] {
            let error = synth_error(permanent, seconds(1));
            assert_eq!(retry.decision(&error, 0, seconds(20)), RetryDecision::Stop);
        }
    }

    #[test]
    fn honors_retry_after_and_the_total_time_budget() {
        let retry = RetryConfig::new(4, seconds(1), seconds(3)).unwrap();
        let limited = synth_error(ErrorCode::RateLimit, seconds(12));
        assert_eq!(upstream_retry_after(&limited), Some(seconds(12)));
        assert_eq!(
            retry.decision(&limited, 2, seconds(20)),
            RetryDecision::Retry {
                after: seconds(12),
                reason: RetryReason::RateLimit,
            }
        );
        for remaining in [Duration::ZERO, seconds(11), seconds(12)] {
            assert_eq!(retry.decision(&limited, 0, remaining), RetryDecision::Stop);
        }
        let unavailable = synth_error(ErrorCode::ProviderUnavailable, seconds(1));
        assert_eq!(
            retry.decision(&unavailable, 2, seconds(20)),
            RetryDecision::Retry {
                after: seconds(3),
                reason: RetryReason::ProviderUnavailable,
            }
        );
    }

    #[test]
    fn backoff_math_handles_large_retry_counts_and_durations() {
        let error = SdkError::new(ErrorCode::Timeout);
        let retry = RetryConfig::new(u32::MAX, Duration::from_nanos(1), seconds(99)).unwrap();
        assert_eq!(
            retry.decision(&error, 34, Duration::MAX),
            RetryDecision::Retry {
                after: Duration::from_nanos(1 << 34),
                reason: RetryReason::Timeout,
            }
        );
        assert_eq!(
            retry.decision(&error, u32::MAX - 1, Duration::MAX),
            RetryDecision::Retry {
                after: seconds(99),
                reason: RetryReason::Timeout,
            }
        );
        let large = RetryConfig::new(17, Duration::MAX / 2, Duration::MAX).unwrap();
        assert_eq!(
            large.decision(&error, 10, Duration::MAX),
            RetryDecision::Stop
        );
    }

    #[test]
    fn sliding_window_counts_attempts_and_only_attempts() {
        let mut limiter = RateLimiter::new(Some(RateLimit::new(2, seconds(5)).unwrap()));
        for _ in 0..3 {
            assert_eq!(limiter.delay(seconds(1)), None);
        }
        assert_eq!(limiter.acquire(seconds(1)), RateDecision::Granted);
        assert_eq!(limiter.acquire(seconds(3)), RateDecision::Granted);
        assert_eq!(limiter.acquire(seconds(4)), RateDecision::Delay(seconds(2)));
        assert_eq!(limiter.delay(seconds(5)), Some(seconds(1)));
        assert_eq!(limiter.acquire(seconds(6)), RateDecision::Granted);
        assert_eq!(limiter.acquire(seconds(6)), RateDecision::Delay(seconds(2)));
        assert_eq!(limiter.acquire(seconds(8)), RateDecision::Granted);
        assert_eq!(limiter.acquire(seconds(9)), RateDecision::Delay(seconds(2)));
        assert_eq!(limiter.acquire(seconds(8)), RateDecision::Delay(seconds(2)));
    }

    #[test]
    fn upstream_deferrals_apply_with_or_without_a_local_window() {
        let mut limiter = RateLimiter::new(Some(RateLimit::new(1, seconds(5)).unwrap()));
        assert_eq!(limiter.acquire(seconds(0)), RateDecision::Granted);
        limiter.defer_for(seconds(1), seconds(2));
        assert_eq!(limiter.delay(seconds(2)), Some(seconds(3)));
        limiter.defer_for(seconds(3), seconds(9));
        limiter.defer_for(seconds(4), seconds(2));
        assert_eq!(
            limiter.acquire(seconds(11)),
            RateDecision::Delay(seconds(1))
        );
        assert_eq!(limiter.acquire(seconds(12)), RateDecision::Granted);

        let mut unlimited = RateLimiter::new(None);
        assert_eq!(unlimited.acquire(seconds(30)), RateDecision::Granted);
        unlimited.defer_for(seconds(30), Duration::from_secs(86_400));
        assert_eq!(
            unlimited.acquire(seconds(30 + 3_601)),
            RateDecision::Delay(Duration::from_secs(86_400 - 3_601))
        );
        assert_eq!(
            unlimited.acquire(seconds(30 + 86_400)),
            RateDecision::Granted
        );
        unlimited.defer_for(seconds(30 + 86_400), Duration::MAX);
        assert_eq!(
            unlimited.delay(seconds(30 + 86_400)),
            Some(openfood_provider::MAX_RETRY_AFTER)
        );
        let mut near_end = RateLimiter::new(Some(RateLimit::new(1, Duration::MAX).unwrap()));
        assert_eq!(near_end.acquire(seconds(30)), RateDecision::Granted);
        assert_eq!(near_end.delay(Duration::MAX), Some(seconds(30)));
    }

    #[test]
    fn circuit_counts_consecutive_health_failures_only() {
        let breaker = CircuitBreaker::new(CircuitBreakerConfig::new(2, seconds(5)).unwrap());
        let timeout = SdkError::new(ErrorCode::Timeout);
        let limit = SdkError::new(ErrorCode::RateLimit);
        let cancelled = SdkError::new(ErrorCode::Cancelled);
        let unavailable = SdkError::new(ErrorCode::ProviderUnavailable);
        for (time, error) in [
            (0, Some(&timeout)),
            (1, Some(&limit)),
            (2, None),
            (3, Some(&unavailable)),
            (4, Some(&cancelled)),
            (5, Some(&timeout)),
        ] {
            breaker
                .admit(seconds(time))
                .unwrap()
                .complete(seconds(time), error);
        }
        assert_eq!(
            breaker.admit(seconds(6)).err(),
            Some(CircuitRejection::Open {
                retry_after: seconds(4)
            })
        );
    }

    #[test]
    fn circuit_allows_one_probe_and_cancellation_or_drop_releases_it() {
        let breaker = CircuitBreaker::new(CircuitBreakerConfig::new(1, seconds(5)).unwrap());
        let timeout = SdkError::new(ErrorCode::Timeout);
        let closed = SdkError::new(ErrorCode::ClientClosed);
        let stale = breaker.admit(seconds(1)).unwrap();
        breaker
            .admit(seconds(1))
            .unwrap()
            .complete(seconds(2), Some(&timeout));
        let first_probe = breaker.admit(seconds(7)).unwrap();
        assert_eq!(
            breaker.admit(seconds(7)).err(),
            Some(CircuitRejection::HalfOpen)
        );
        stale.complete(seconds(7), None);
        assert_eq!(
            breaker.admit(seconds(7)).err(),
            Some(CircuitRejection::HalfOpen)
        );
        drop(first_probe);
        breaker
            .admit(seconds(7))
            .unwrap()
            .complete(seconds(8), Some(&closed));
        breaker
            .admit(seconds(8))
            .unwrap()
            .complete(seconds(9), Some(&timeout));
        assert_eq!(
            breaker.admit(seconds(10)).err(),
            Some(CircuitRejection::Open {
                retry_after: seconds(4)
            })
        );
        breaker
            .admit(seconds(14))
            .unwrap()
            .complete(seconds(15), None);
        assert!(breaker.admit(seconds(15)).is_ok());
        assert!(breaker.admit(seconds(15)).is_ok());
    }

    #[test]
    fn half_open_probe_requires_healthy_response_and_non_availability_errors_keep_streak() {
        let breaker = CircuitBreaker::new(CircuitBreakerConfig::new(2, seconds(5)).unwrap());
        let timeout = SdkError::new(ErrorCode::Timeout);
        let rate_limit = SdkError::new(ErrorCode::RateLimit);
        let parse = SdkError::new(ErrorCode::Parse);
        let auth = SdkError::new(ErrorCode::Authentication);

        // One availability failure followed by non-availability error must NOT reset failure streak.
        assert_eq!(
            breaker
                .admit(seconds(0))
                .unwrap()
                .complete(seconds(0), Some(&timeout)),
            None
        );
        assert_eq!(
            breaker
                .admit(seconds(1))
                .unwrap()
                .complete(seconds(1), Some(&parse)),
            None
        );
        assert_eq!(
            breaker
                .admit(seconds(2))
                .unwrap()
                .complete(seconds(2), Some(&timeout)),
            Some(CircuitTransition::Opened)
        );

        // Half-open probe failing with RateLimit, Parse, or Authentication must NOT close the circuit.
        for (idx, err) in [&rate_limit, &parse, &auth].into_iter().enumerate() {
            let now = seconds(7 + idx as u64);
            let permit = breaker.admit(now).unwrap();
            assert!(permit.is_probe());
            assert_eq!(permit.complete(now, Some(err)), None);
            let still_open = breaker.admit(now).unwrap();
            assert!(still_open.is_probe());
            assert_eq!(breaker.admit(now).err(), Some(CircuitRejection::HalfOpen));
            still_open.abandon(now);
        }

        // Only a healthy response closes the half-open probe.
        let probe = breaker.admit(seconds(15)).unwrap();
        assert_eq!(
            probe.complete(seconds(15), None),
            Some(CircuitTransition::Closed)
        );
        assert!(breaker.admit(seconds(15)).is_ok());
    }

    #[test]
    fn circuit_cooldown_preserves_remaining_time_at_the_clock_limit() {
        let breaker = CircuitBreaker::new(CircuitBreakerConfig::new(1, Duration::MAX).unwrap());
        let failure = SdkError::new(ErrorCode::Network);
        breaker
            .admit(seconds(1))
            .unwrap()
            .complete(seconds(1), Some(&failure));
        assert_eq!(
            breaker.admit(Duration::MAX).err(),
            Some(CircuitRejection::Open {
                retry_after: seconds(1)
            })
        );
        assert_eq!(
            breaker.admit(seconds(1)).err(),
            Some(CircuitRejection::Open {
                retry_after: seconds(1)
            })
        );
    }
}
