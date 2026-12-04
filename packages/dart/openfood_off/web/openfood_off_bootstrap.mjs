import initialize, { openfood_provider_id, openfood_provider_open } from './openfood_off_web.js';
import { registerProviderModule } from './openfood_bootstrap.mjs';

export const ready = initialize().then(() => {
  registerProviderModule('off', openfood_provider_id, openfood_provider_open);
});
