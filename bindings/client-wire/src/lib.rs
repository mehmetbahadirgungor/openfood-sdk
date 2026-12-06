//! Typed policy settings and local diagnostics shared by language bindings.

#![forbid(unsafe_code)]

mod config;

#[cfg(all(feature = "host-callbacks", not(target_arch = "wasm32")))]
pub mod callback;

#[cfg(any(
    all(feature = "native-diagnostics", not(target_arch = "wasm32")),
    all(feature = "browser-diagnostics", target_arch = "wasm32")
))]
pub mod diagnostics;

pub use config::{client_config, provider_config};
