//! Flutter Rust Bridge adapter for the provider-independent OpenFood SDK.

pub mod api;
mod configuration;
mod frb_generated;
mod handle;
mod provider;
mod ranking;
#[cfg(target_arch = "wasm32")]
mod web_provider;
mod wire;
