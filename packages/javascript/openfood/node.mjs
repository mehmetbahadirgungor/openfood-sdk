import { existsSync } from "node:fs";
import { createRequire } from "node:module";
import { calculate, convert, CoreClient, NativeProvider, normalizeFood } from "./dist/client.js";
import { SdkError } from "./dist/models.js";

export * from "./dist/models.js";
export { NativeProvider };

const require = createRequire(import.meta.url);
let binding;

function nativeBinding() {
  if (binding === undefined) {
    const binary = `./native/${process.platform}-${process.arch}/openfood.node`;
    if (!existsSync(new URL(binary, import.meta.url))) throw new SdkError("unsupported_operation");
    binding = require(binary);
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
