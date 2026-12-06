// The native exports are exercised by the Node test runner with a real addon.
#[cfg(all(not(target_arch = "wasm32"), not(test)))]
mod node;

#[cfg(all(target_arch = "wasm32", not(test)))]
mod web;

#[cfg(not(test))]
mod bridge_callback;
#[cfg(not(test))]
mod model_wire;
#[cfg(not(test))]
mod provider;
#[cfg(not(test))]
mod ranking;
