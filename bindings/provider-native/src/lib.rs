//! Native provider ABI. Each library owns its handles and allocates and frees its own replies.

#![cfg(not(target_arch = "wasm32"))]

#[doc(hidden)]
pub mod abi;
mod host;
#[doc(hidden)]
pub mod plugin;

pub use host::load_provider;
