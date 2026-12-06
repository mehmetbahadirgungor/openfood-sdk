import { SdkError, WebProvider } from "openfood/browser";

let loading;

function providerModule() {
  loading ??= import("./wasm/openfood_usda_web.js").then(async (module) => {
    await module.default();
    return module;
  }).catch(() => {
    loading = undefined;
    throw new SdkError("provider_unavailable");
  });
  return loading;
}

export class UsdaProvider extends WebProvider {
  static async withProxy({ baseUrl }) {
    const module = await providerModule();
    return new UsdaProvider("usda", module.openfood_provider_id, module.openfood_provider_open, {
      access: "proxy", base_url: baseUrl,
    });
  }
}
