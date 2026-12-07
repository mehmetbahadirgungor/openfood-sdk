import { existsSync } from "node:fs";
import { createRequire } from "node:module";
import { calculate, convert, CoreClient, NativeProvider, normalizeFood } from "./dist/client.js";
import { SdkError } from "./dist/models.js";

export {
  encodeFood, getNutrient, nutrientIds, per100g, per100ml, perServing, providerCapabilities,
  SdkError, serving, standardNutrients, Unit,
} from "./dist/models.js";
export { NativeProvider };

const require = createRequire(import.meta.url);
let binding;

function resolveNativeBinary() {
  const relPaths = [];
  const pkgPaths = [];
  const target = `${process.platform}-${process.arch}`;
  if (process.platform === "linux") {
    const libc = process.report?.getReport?.()?.header?.glibcVersionRuntime ? "gnu" : "musl";
    relPaths.push(`./native/${target}-${libc}/openfood.node`);
    pkgPaths.push(`@openfood/openfood-${target}-${libc}/openfood.node`);
  }
  relPaths.push(`./native/${target}/openfood.node`);
  pkgPaths.push(`@openfood/openfood-${target}/openfood.node`);
  for (const rel of relPaths) {
    if (existsSync(new URL(rel, import.meta.url))) return rel;
  }
  for (const pkgPath of pkgPaths) {
    try {
      return require.resolve(pkgPath);
    } catch {
      // Optional platform package not installed.
    }
  }
  return null;
}

function nativeBinding() {
  if (binding === undefined) {
    const binary = resolveNativeBinary();
    if (binary === null) throw new SdkError("unsupported_operation");
    let loaded;
    try {
      loaded = require(binary);
    } catch {
      throw new SdkError("unsupported_operation");
    }
    if (loaded === null || typeof loaded !== "object" || typeof loaded.Client !== "function" ||
        typeof loaded.openfoodAbiVersion !== "function" || loaded.openfoodAbiVersion() !== 1) {
      throw new SdkError("unsupported_operation");
    }
    binding = loaded;
  }
  return binding;
}

export class OpenFoodClient extends CoreClient {
  constructor(options) {
    super(nativeBinding(), options);
  }
}

export function normalizeFoodJson(json) { return normalizeFood(nativeBinding(), json); }
export function convertUnit(amount, from, to) { return convert(nativeBinding(), amount, from, to); }
export function calculateNutrition(nutrition, amount, unit) {
  return calculate(nativeBinding(), nutrition, amount, unit);
}
