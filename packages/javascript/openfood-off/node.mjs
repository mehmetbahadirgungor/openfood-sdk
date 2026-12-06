import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { NativeProvider, SdkError } from "openfood";

function libraryPath() {
  const file = {
    darwin: "libopenfood_off_native.dylib",
    linux: "libopenfood_off_native.so",
    win32: "openfood_off_native.dll",
  }[process.platform];
  if (file === undefined) throw new SdkError("unsupported_operation");
  const url = new URL(`./native/${process.platform}-${process.arch}/${file}`, import.meta.url);
  if (!existsSync(url)) throw new SdkError("provider_unavailable");
  return fileURLToPath(url);
}

export class OpenFoodFactsProvider extends NativeProvider {
  constructor(options) {
    if (options === null || typeof options !== "object" || Array.isArray(options) || typeof options.userAgent !== "string") {
      throw new SdkError("invalid_request");
    }
    for (const key of Object.keys(options)) {
      if (key !== "userAgent" && key !== "productBase" && key !== "searchBase") {
        throw new SdkError("invalid_request");
      }
    }
    const { userAgent, productBase, searchBase } = options;
    if ((productBase === undefined) !== (searchBase === undefined)) {
      throw new SdkError("invalid_request");
    }
    if (productBase !== undefined && (typeof productBase !== "string" || typeof searchBase !== "string")) {
      throw new SdkError("invalid_request");
    }
    const config = { user_agent: userAgent };
    if (productBase !== undefined) {
      config.endpoints = { product_base: productBase, search_base: searchBase };
    }
    super("off", libraryPath(), config);
  }
}
