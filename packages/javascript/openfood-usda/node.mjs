import { existsSync } from "node:fs";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import { NativeProvider, SdkError } from "openfood";

const require = createRequire(import.meta.url);
const proxy = Symbol("FoodData Central proxy");

function libraryPath() {
  const file = {
    darwin: "libopenfood_usda_native.dylib",
    linux: "libopenfood_usda_native.so",
    win32: "openfood_usda_native.dll",
  }[process.platform];
  if (file === undefined) throw new SdkError("unsupported_operation");
  const target = `${process.platform}-${process.arch}`;
  const relPaths = [];
  const pkgPaths = [];
  if (process.platform === "linux") {
    const libc = process.report?.getReport?.()?.header?.glibcVersionRuntime ? "gnu" : "musl";
    relPaths.push(`./native/${target}-${libc}/${file}`);
    pkgPaths.push(`@openfood/openfood-usda-${target}-${libc}/${file}`);
  }
  relPaths.push(`./native/${target}/${file}`);
  pkgPaths.push(`@openfood/openfood-usda-${target}/${file}`);
  for (const rel of relPaths) {
    const url = new URL(rel, import.meta.url);
    if (existsSync(url)) return fileURLToPath(url);
  }
  for (const pkgPath of pkgPaths) {
    try {
      return require.resolve(pkgPath);
    } catch {
      // Optional platform package not installed.
    }
  }
  throw new SdkError("provider_unavailable");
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
