import initialize, * as openfood from './openfood_dart_bridge.js';

// FRB resolves Rust exports through this global after initialization.
globalThis.openfoodDartBridgeReady ??= initialize().then(() => {
  globalThis.openfood_dart_wasm = openfood;
});

export const ready = globalThis.openfoodDartBridgeReady;
