use std::{num::NonZeroUsize, time::Duration};

use openfood::{
    CircuitBreakerConfig, ClientConfig, ErrorCode, LogLevel, ProviderConfig, QueryOptions,
    RateLimit, ResilienceConfig, RetryConfig, SdkError,
    provider::{ProviderLimits, RequestQuota},
};
use serde::{Deserialize, de::DeserializeOwned};

#[derive(Default, Deserialize)]
#[serde(deny_unknown_fields)]
struct ClientSettings {
    defaults: Option<QueryOptions>,
    max_concurrent_providers: Option<NonZeroUsize>,
    cache: Option<CacheSettings>,
    resilience: Option<ResilienceSettings>,
    log_level: Option<LogLevelSetting>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct CacheSettings {
    enabled: Option<bool>,
    max_entries: Option<NonZeroUsize>,
    ttl: Option<Duration>,
}

#[derive(Deserialize)]
#[serde(rename_all = "snake_case")]
enum LogLevelSetting {
    None,
    Error,
    Warning,
    Info,
    Debug,
}

impl From<LogLevelSetting> for LogLevel {
    fn from(level: LogLevelSetting) -> Self {
        match level {
            LogLevelSetting::None => Self::None,
            LogLevelSetting::Error => Self::Error,
            LogLevelSetting::Warning => Self::Warning,
            LogLevelSetting::Info => Self::Info,
            LogLevelSetting::Debug => Self::Debug,
        }
    }
}

#[derive(Default, Deserialize)]
#[serde(deny_unknown_fields)]
struct ProviderSettings {
    enabled: Option<bool>,
    priority: Option<i32>,
    defaults: Option<QueryOptions>,
    cache_ttl: Option<Duration>,
    resilience: Option<ResilienceSettings>,
    max_cache_ttl: Option<Duration>,
    quota: Option<RequestQuota>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct ResilienceSettings {
    timeout: Option<Duration>,
    retry: Option<RetrySettings>,
    circuit_breaker: Option<CircuitBreakerSettings>,
    rate_limit: Option<RequestQuota>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RetrySettings {
    max_retries: Option<u32>,
    initial_backoff: Option<Duration>,
    max_backoff: Option<Duration>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct CircuitBreakerSettings {
    failure_threshold: Option<u32>,
    cooldown: Option<Duration>,
}

impl ResilienceSettings {
    fn resolve(self, defaults: ResilienceConfig) -> Result<ResilienceConfig, SdkError> {
        let mut retry = defaults.retry();
        if let Some(settings) = self.retry {
            retry = RetryConfig::new(
                settings.max_retries.unwrap_or(retry.max_retries()),
                settings.initial_backoff.unwrap_or(retry.initial_backoff()),
                settings.max_backoff.unwrap_or(retry.max_backoff()),
            )
            .map_err(invalid_config)?;
        }
        let mut circuit_breaker = defaults.circuit_breaker();
        if let Some(settings) = self.circuit_breaker {
            circuit_breaker = CircuitBreakerConfig::new(
                settings
                    .failure_threshold
                    .unwrap_or(circuit_breaker.failure_threshold()),
                settings.cooldown.unwrap_or(circuit_breaker.cooldown()),
            )
            .map_err(invalid_config)?;
        }
        let rate_limit = self
            .rate_limit
            .map(|limit| RateLimit::new(limit.max_attempts.get(), limit.window))
            .transpose()
            .map_err(invalid_config)?;
        ResilienceConfig::new(
            self.timeout.unwrap_or(defaults.timeout()),
            retry,
            circuit_breaker,
            rate_limit.or(defaults.rate_limit()),
        )
        .map_err(invalid_config)
    }
}

/// Apply supplied client settings over the shared SDK defaults.
pub fn client_config(json: Option<&str>) -> Result<ClientConfig, SdkError> {
    let settings: ClientSettings = decode(json)?;
    let mut config = ClientConfig::default();
    config.defaults = settings.defaults.unwrap_or_default();
    config.max_concurrent_providers = settings
        .max_concurrent_providers
        .unwrap_or(config.max_concurrent_providers);
    if let Some(cache) = settings.cache {
        config.cache.enabled = cache.enabled.unwrap_or(config.cache.enabled);
        config.cache.max_entries = cache.max_entries.unwrap_or(config.cache.max_entries);
        config.cache.ttl = cache.ttl.unwrap_or(config.cache.ttl);
    }
    if let Some(resilience) = settings.resilience {
        config.resilience = resilience.resolve(config.resilience)?;
    }
    config.log_level = settings.log_level.map_or(config.log_level, LogLevel::from);
    Ok(config)
}

/// Resolve registration settings and source limits without inspecting credentials.
pub fn provider_config(
    json: Option<&str>,
    default_resilience: ResilienceConfig,
) -> Result<(ProviderConfig, ProviderLimits), SdkError> {
    let settings: ProviderSettings = decode(json)?;
    Ok((
        ProviderConfig {
            enabled: settings.enabled.unwrap_or(true),
            priority: settings.priority,
            defaults: settings.defaults.unwrap_or_default(),
            cache_ttl: settings.cache_ttl,
            resilience: settings
                .resilience
                .map(|resilience| resilience.resolve(default_resilience))
                .transpose()?,
        },
        ProviderLimits {
            max_cache_ttl: settings.max_cache_ttl,
            quota: settings.quota,
            ..ProviderLimits::default()
        },
    ))
}

fn decode<T: Default + DeserializeOwned>(json: Option<&str>) -> Result<T, SdkError> {
    json.map_or_else(
        || Ok(T::default()),
        |json| serde_json::from_str(json).map_err(invalid_config),
    )
}

fn invalid_config(_: impl Sized) -> SdkError {
    SdkError::new(ErrorCode::InvalidRequest)
}
