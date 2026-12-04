import initialize, { openfood_provider_id, openfood_provider_open } from './openfood_usda_web.js';
import { registerProviderModule } from './openfood_bootstrap.mjs';

export const ready = initialize().then(() => {
  registerProviderModule('usda', openfood_provider_id, openfood_provider_open);
});
