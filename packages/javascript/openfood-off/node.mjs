import { existsSync } from "node:fs";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import { NativeProvider, SdkError } from "openfood";

const require = createRequire(import.meta.url);

function libraryPath() {
  const file = {
    darwin: "libopenfood_off_native.dylib",
    linux: "libopenfood_off_native.so",
    win32: "openfood_off_native.dll",
  }[process.platform];
  if (file === undefined) throw new SdkError("unsupported_operation");
  const target = `${process.platform}-${process.arch}`;
  const relPaths = [];
  const pkgPaths = [];
  if (process.platform === "linux") {
    const libc = process.report?.getReport?.()?.header?.glibcVersionRuntime ? "gnu" : "musl";
    relPaths.push(`./native/${target}-${libc}/${file}`);
    pkgPaths.push(`@openfood/openfood-off-${target}-${libc}/${file}`);
  }
  relPaths.push(`./native/${target}/${file}`);
  pkgPaths.push(`@openfood/openfood-off-${target}/${file}`);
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
