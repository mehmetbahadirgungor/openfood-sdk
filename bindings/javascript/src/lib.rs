// The native exports are exercised by the Node test runner with a real addon.
#[cfg(all(not(target_arch = "wasm32"), not(test)))]
mod node;
