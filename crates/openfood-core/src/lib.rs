//! Provider-independent orchestration for the OpenFood SDK.

#![forbid(unsafe_code)]

mod aggregation;
mod cache;
mod client;
mod policy;
mod resilience;
mod response_cache;
mod routing;
mod transport;

pub use aggregation::{AsyncRanker, AsyncRankerRef, RankerRef, RankingCandidate};
pub use cache::CacheConfig;
pub use client::{ClientConfig, ClientLifecycle, OpenFoodClient, ProviderConfig, ProviderInfo};
pub use policy::{LogLevel, ProviderStatus};
pub use resilience::{
    CircuitBreakerConfig, RateLimit, ResilienceConfig, ResilienceConfigError, RetryConfig,
    RetryDecision, RetryReason,
};
pub use routing::SearchPage;
