use std::{num::NonZeroUsize, time::Duration};

use openfood::{
    CircuitBreakerConfig, ClientConfig, LogLevel, ProviderConfig, QueryOptions, RateLimit,
    ResilienceConfig, RetryConfig, SdkError,
    provider::{ProviderLimits, RequestQuota},
};

use crate::{
    api::{
        BridgeClientConfig, BridgeLogLevel, BridgeProviderConfig, BridgeRateLimit,
        BridgeResilienceConfig,
    },
    wire::invalid_request,
};

pub(crate) fn query_options(json: Option<String>) -> Result<QueryOptions, SdkError> {
    json.as_deref().map_or_else(
        || Ok(QueryOptions::default()),
        |json| serde_json::from_str(json).map_err(invalid_request),
    )
}

fn size(value: u32) -> Result<NonZeroUsize, SdkError> {
    NonZeroUsize::new(value as usize).ok_or_else(|| invalid_request(()))
}

fn duration(millis: Option<u64>, default: Duration) -> Duration {
    millis.map_or(default, Duration::from_millis)
}

fn rate_limit(limit: BridgeRateLimit) -> Result<RateLimit, SdkError> {
    RateLimit::new(
        limit.max_attempts,
        Duration::from_millis(limit.window_millis),
    )
    .map_err(invalid_request)
}

fn resilience_config(config: BridgeResilienceConfig) -> Result<ResilienceConfig, SdkError> {
    let defaults = ResilienceConfig::default();
    let retry = defaults.retry();
    let circuit_breaker = defaults.circuit_breaker();
    ResilienceConfig::new(
        duration(config.timeout_millis, defaults.timeout()),
        RetryConfig::new(
            config.max_retries.unwrap_or(retry.max_retries()),
            duration(config.initial_backoff_millis, retry.initial_backoff()),
            duration(config.max_backoff_millis, retry.max_backoff()),
        )
        .map_err(invalid_request)?,
        CircuitBreakerConfig::new(
            config
                .failure_threshold
                .unwrap_or(circuit_breaker.failure_threshold()),
            duration(config.cooldown_millis, circuit_breaker.cooldown()),
        )
        .map_err(invalid_request)?,
        config.rate_limit.map(rate_limit).transpose()?,
    )
    .map_err(invalid_request)
}

pub(crate) fn client_config(config: Option<BridgeClientConfig>) -> Result<ClientConfig, SdkError> {
    let mut resolved = ClientConfig::default();
    if let Some(config) = config {
        resolved.defaults = query_options(config.defaults_json)?;
        if let Some(max_concurrent_providers) = config.max_concurrent_providers {
            resolved.max_concurrent_providers = size(max_concurrent_providers)?;
        }
        if let Some(max_entries) = config.cache_max_entries {
            resolved.cache.max_entries = size(max_entries)?;
        }
        resolved.cache.enabled = config.cache_enabled.unwrap_or(resolved.cache.enabled);
        resolved.cache.ttl = duration(config.cache_ttl_millis, resolved.cache.ttl);
        if let Some(resilience) = config.resilience {
            resolved.resilience = resilience_config(resilience)?;
        }
        if let Some(log_level) = config.log_level {
            resolved.log_level = match log_level {
                BridgeLogLevel::None => LogLevel::None,
                BridgeLogLevel::Error => LogLevel::Error,
                BridgeLogLevel::Warning => LogLevel::Warning,
                BridgeLogLevel::Info => LogLevel::Info,
                BridgeLogLevel::Debug => LogLevel::Debug,
            };
        }
    }
    Ok(resolved)
}

pub(crate) fn provider_config(
    config: Option<BridgeProviderConfig>,
) -> Result<(ProviderConfig, ProviderLimits), SdkError> {
    let Some(config) = config else {
        return Ok((ProviderConfig::default(), ProviderLimits::default()));
    };
    let quota = config
        .quota
        .map(|limit| {
            let max_attempts = limit.max_attempts.try_into().map_err(invalid_request)?;
            let window = rate_limit(limit)?.window();
            Ok::<_, SdkError>(RequestQuota {
                max_attempts,
                window,
            })
        })
        .transpose()?;
    Ok((
        ProviderConfig {
            enabled: config.enabled.unwrap_or(true),
            priority: config.priority,
            defaults: query_options(config.defaults_json)?,
            cache_ttl: config.cache_ttl_millis.map(Duration::from_millis),
            resilience: config.resilience.map(resilience_config).transpose()?,
        },
        ProviderLimits {
            max_cache_ttl: config.max_cache_ttl_millis.map(Duration::from_millis),
            quota,
            ..ProviderLimits::default()
        },
    ))
}
