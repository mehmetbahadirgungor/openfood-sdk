import { SdkError, WebProvider } from "openfood/browser";

let loading;

function providerModule() {
  loading ??= import("./wasm/openfood_off_web.js").then(async (module) => {
    await module.default();
    return module;
  }).catch(() => {
    loading = undefined;
    throw new SdkError("provider_unavailable");
  });
  return loading;
}

export class OpenFoodFactsProvider extends WebProvider {
  static async create({ userAgent, productBase, searchBase }) {
    if ((productBase === undefined) !== (searchBase === undefined)) throw new SdkError("invalid_request");
    const configuration = { user_agent: userAgent };
    if (productBase !== undefined) {
      configuration.endpoints = { product_base: productBase, search_base: searchBase };
    }
    const module = await providerModule();
    return new OpenFoodFactsProvider("off", module.openfood_provider_id, module.openfood_provider_open, configuration);
  }
}
