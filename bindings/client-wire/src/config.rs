use std::{num::NonZeroUsize, time::Duration};

use openfood::{
    CircuitBreakerConfig, ClientConfig, ErrorCode, LogLevel, ProviderConfig, QueryOptions,
    RateLimit, ResilienceConfig, RetryConfig, SdkError,
    provider::{ProviderLimits, RequestQuota},
};
use serde::{Deserialize, Deserializer, de::DeserializeOwned};

const MAX_CONFIG_BYTES: usize = 64 * 1024;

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
    #[serde(default, deserialize_with = "deserialize_nullable")]
    rate_limit: Option<Option<RequestQuota>>,
}

fn deserialize_nullable<'de, D, T>(deserializer: D) -> Result<Option<Option<T>>, D::Error>
where
    D: Deserializer<'de>,
    T: Deserialize<'de>,
{
    Deserialize::deserialize(deserializer).map(Some)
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
            let max_retries = settings.max_retries.unwrap_or(retry.max_retries());
            let fallback = RetryConfig::default();
            let default_initial = if max_retries > 0 && retry.max_retries() == 0 {
                fallback.initial_backoff()
            } else {
                retry.initial_backoff()
            };
            let default_max = if max_retries > 0 && retry.max_retries() == 0 {
                fallback.max_backoff()
            } else {
                retry.max_backoff()
            };
            retry = RetryConfig::new(
                max_retries,
                settings.initial_backoff.unwrap_or(default_initial),
                settings.max_backoff.unwrap_or(default_max),
            )
            .map_err(invalid_config)?;
        }
        let mut circuit_breaker = defaults.circuit_breaker();
        if let Some(settings) = self.circuit_breaker {
            let failure_threshold = settings
                .failure_threshold
                .unwrap_or(circuit_breaker.failure_threshold());
            let default_cooldown =
                if failure_threshold > 0 && circuit_breaker.failure_threshold() == 0 {
                    CircuitBreakerConfig::default().cooldown()
                } else {
                    circuit_breaker.cooldown()
                };
            circuit_breaker = CircuitBreakerConfig::new(
                failure_threshold,
                settings.cooldown.unwrap_or(default_cooldown),
            )
            .map_err(invalid_config)?;
        }
        let rate_limit = match self.rate_limit {
            None => defaults.rate_limit(),
            Some(None) => None,
            Some(Some(limit)) => Some(
                RateLimit::new(limit.max_attempts.get(), limit.window).map_err(invalid_config)?,
            ),
        };
        ResilienceConfig::new(
            self.timeout.unwrap_or(defaults.timeout()),
            retry,
            circuit_breaker,
            rate_limit,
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
    if let Some(quota) = &settings.quota {
        RateLimit::new(quota.max_attempts.get(), quota.window).map_err(invalid_config)?;
    }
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
        |json| {
            if json.len() > MAX_CONFIG_BYTES {
                return Err(invalid_config(()));
            }
            serde_json::from_str(json).map_err(invalid_config)
        },
    )
}

fn invalid_config(_: impl Sized) -> SdkError {
    SdkError::new(ErrorCode::InvalidRequest)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn enforces_config_size_quota_validation_and_resilience_overrides() {
        let oversized = format!(r#"{{"log_level":"{}"}}"#, "a".repeat(MAX_CONFIG_BYTES));
        assert_eq!(
            client_config(Some(&oversized)).err().unwrap().code(),
            ErrorCode::InvalidRequest
        );

        let disabled_retry = ResilienceConfig::new(
            Duration::from_secs(5),
            RetryConfig::disabled(),
            CircuitBreakerConfig::default(),
            Some(RateLimit::new(3, Duration::from_secs(10)).unwrap()),
        )
        .unwrap();

        let (provider_cfg, _) = provider_config(
            Some(
                r#"{"resilience":{"retry":{"max_retries":2},"circuit_breaker":{"failure_threshold":3},"rate_limit":null}}"#,
            ),
            disabled_retry,
        )
        .unwrap();
        let resolved = provider_cfg.resilience.unwrap();
        assert_eq!(resolved.retry().max_retries(), 2);
        assert!(resolved.retry().initial_backoff() > Duration::ZERO);
        assert_eq!(resolved.circuit_breaker().failure_threshold(), 3);
        assert!(resolved.circuit_breaker().cooldown() > Duration::ZERO);
        assert!(resolved.rate_limit().is_none());

        let (inherited, _) = provider_config(Some(r#"{"resilience":{}}"#), disabled_retry).unwrap();
        assert_eq!(
            inherited
                .resilience
                .unwrap()
                .rate_limit()
                .map(|limit| limit.max_attempts()),
            Some(3)
        );

        assert_eq!(
            provider_config(
                Some(r#"{"quota":{"max_attempts":1,"window":{"secs":0,"nanos":0}}}"#),
                disabled_retry
            )
            .unwrap_err()
            .code(),
            ErrorCode::InvalidRequest
        );
    }

    #[test]
    fn decodes_client_config_fields_and_log_levels() {
        let default_cfg = client_config(None).unwrap();
        assert_eq!(
            default_cfg.max_concurrent_providers,
            ClientConfig::default().max_concurrent_providers
        );

        let custom = client_config(Some(
            r#"{"max_concurrent_providers":4,"cache":{"enabled":false,"max_entries":16,"ttl":{"secs":60,"nanos":0}},"resilience":{"timeout":{"secs":2,"nanos":0}},"log_level":"info"}"#,
        ))
        .unwrap();
        assert_eq!(custom.max_concurrent_providers.get(), 4);
        assert!(!custom.cache.enabled);
        assert_eq!(custom.cache.max_entries.get(), 16);
        assert_eq!(custom.cache.ttl, Duration::from_secs(60));
        assert_eq!(custom.resilience.timeout(), Duration::from_secs(2));
        assert_eq!(custom.log_level, LogLevel::Info);

        for (raw, expected) in [
            ("none", LogLevel::None),
            ("error", LogLevel::Error),
            ("warning", LogLevel::Warning),
            ("debug", LogLevel::Debug),
        ] {
            let cfg = client_config(Some(&format!(r#"{{"log_level":"{raw}"}}"#))).unwrap();
            assert_eq!(cfg.log_level, expected);
        }
    }
}
