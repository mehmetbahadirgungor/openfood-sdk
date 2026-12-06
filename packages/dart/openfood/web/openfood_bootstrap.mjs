import initialize, * as openfood from './openfood_dart_bridge.js';

// FRB resolves Rust exports through this global after initialization.
globalThis.openfoodDartBridgeReady ??= initialize()
  .then(() => {
    globalThis.openfood_dart_wasm = openfood;
  })
  .catch((error) => {
    globalThis.openfoodDartBridgeReady = undefined;
    throw error;
  });

export const ready = globalThis.openfoodDartBridgeReady;

const providers = globalThis.openfoodDartProviderModules ??= new Map();

export function registerProviderModule(expectedId, identify, open) {
  const id = identify();
  if (id !== expectedId) throw new Error('Unexpected OpenFood provider identity');
  if (providers.has(id) && providers.get(id) !== open) {
    throw new Error('An OpenFood provider module is already loaded');
  }
  providers.set(id, open);
}
