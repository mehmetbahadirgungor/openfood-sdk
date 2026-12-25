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

const internal = Symbol("openfood-off-browser");

export class OpenFoodFactsProvider extends WebProvider {
  constructor(token, id, identify, open, configuration) {
    if (token !== internal) throw new SdkError("unsupported_operation");
    super(id, identify, open, configuration);
  }

  static async create(options) {
    if (options === null || typeof options !== "object" || Array.isArray(options) || typeof options.userAgent !== "string") {
      throw new SdkError("invalid_request");
    }
    for (const key of Object.keys(options)) {
      if (key !== "userAgent" && key !== "productBase" && key !== "searchBase") {
        throw new SdkError("invalid_request");
      }
    }
    const { userAgent, productBase, searchBase } = options;
    if ((productBase === undefined) !== (searchBase === undefined)) throw new SdkError("invalid_request");
    if (productBase !== undefined && (typeof productBase !== "string" || typeof searchBase !== "string")) {
      throw new SdkError("invalid_request");
    }
    const configuration = { user_agent: userAgent };
    if (productBase !== undefined) {
      configuration.endpoints = { product_base: productBase, search_base: searchBase };
    }
    const module = await providerModule();
    return new OpenFoodFactsProvider(internal, "off", module.openfood_provider_id, module.openfood_provider_open, configuration);
  }
}
