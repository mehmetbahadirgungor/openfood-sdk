//! Provider-independent orchestration for the OpenFood SDK.

#![forbid(unsafe_code)]

mod aggregation;
mod client;
mod routing;
mod transport;

pub use aggregation::RankerRef;
pub use client::{ClientConfig, ClientLifecycle, OpenFoodClient, ProviderConfig, ProviderInfo};
pub use routing::SearchPage;
