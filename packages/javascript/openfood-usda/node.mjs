import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { NativeProvider, SdkError } from "openfood";

const proxy = Symbol("FoodData Central proxy");

function libraryPath() {
  const file = {
    darwin: "libopenfood_usda_native.dylib",
    linux: "libopenfood_usda_native.so",
    win32: "openfood_usda_native.dll",
  }[process.platform];
  if (file === undefined) throw new SdkError("unsupported_operation");
  const url = new URL(`./native/${process.platform}-${process.arch}/${file}`, import.meta.url);
  if (!existsSync(url)) throw new SdkError("provider_unavailable");
  return fileURLToPath(url);
}

function validateOptions(options, expectedKey) {
  if (options === null || typeof options !== "object" || Array.isArray(options)) {
    throw new SdkError("invalid_request");
  }
  const keys = Object.keys(options);
  if (keys.length !== 1 || keys[0] !== expectedKey || typeof options[expectedKey] !== "string") {
    throw new SdkError("invalid_request");
  }
}

export class UsdaProvider extends NativeProvider {
  constructor(options, variant) {
    if (variant !== undefined && variant !== proxy) {
      throw new SdkError("invalid_request");
    }
    let config;
    if (variant === proxy) {
      validateOptions(options, "baseUrl");
      config = { access: "proxy", base_url: options.baseUrl };
    } else {
      validateOptions(options, "apiKey");
      config = { access: "api_key", api_key: options.apiKey };
    }
    super("usda", libraryPath(), config);
  }

  static withProxy(options) {
    return new UsdaProvider(options, proxy);
  }
}
