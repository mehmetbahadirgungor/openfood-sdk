import { existsSync } from "node:fs";
import { createRequire } from "node:module";
import { calculate, convert, CoreClient, NativeProvider, normalizeFood } from "./dist/client.js";
import { SdkError } from "./dist/models.js";

export {
  getNutrient, nutrientIds, per100g, per100ml, perServing, providerCapabilities, SdkError, serving,
  standardNutrients, Unit,
} from "./dist/models.js";
export { NativeProvider };

const require = createRequire(import.meta.url);
let binding;

function nativeBinding() {
  if (binding === undefined) {
    const binary = `./native/${process.platform}-${process.arch}/openfood.node`;
    if (!existsSync(new URL(binary, import.meta.url))) throw new SdkError("unsupported_operation");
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
