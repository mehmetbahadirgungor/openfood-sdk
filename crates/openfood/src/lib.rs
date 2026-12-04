#![doc = include_str!("../README.md")]
#![forbid(unsafe_code)]

pub use openfood_core::{
    AsyncRanker, AsyncRankerRef, CacheConfig, CircuitBreakerConfig, ClientConfig, ClientLifecycle,
    LogLevel, OpenFoodClient, ProviderConfig, ProviderInfo, ProviderStatus, RankerRef,
    RankingCandidate, RateLimit, ResilienceConfig, ResilienceConfigError, RetryConfig,
    RetryDecision, RetryReason, SearchPage,
};
pub use openfood_provider::{
    self as provider, CancellationToken, FoodProvider, ProviderCapabilities, ProviderRef,
    async_trait,
};
pub use openfood_types::*;
