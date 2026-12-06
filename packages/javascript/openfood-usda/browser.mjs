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

const internal = Symbol("openfood-usda-browser");

export class UsdaProvider extends WebProvider {
  constructor(token, id, identify, open, configuration) {
    if (token !== internal) throw new SdkError("unsupported_operation");
    super(id, identify, open, configuration);
  }

  static async withProxy(options) {
    if (options === null || typeof options !== "object" || Array.isArray(options) || typeof options.baseUrl !== "string") {
      throw new SdkError("invalid_request");
    }
    const keys = Object.keys(options);
    if (keys.length !== 1 || keys[0] !== "baseUrl") {
      throw new SdkError("invalid_request");
    }
    const module = await providerModule();
    return new UsdaProvider(internal, "usda", module.openfood_provider_id, module.openfood_provider_open, {
      access: "proxy", base_url: options.baseUrl,
    });
  }
}
