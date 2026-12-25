import initialize, * as wasm from "./wasm/openfood_javascript.js";
import { calculate, convert, CoreClient, normalizeFood, WebProvider } from "./dist/client.js";
import { SdkError } from "./dist/models.js";

export {
  encodeFood, getNutrient, nutrientIds, per100g, per100ml, perServing, providerCapabilities,
  SdkError, serving, standardNutrients, Unit,
} from "./dist/models.js";
export { WebProvider };

let initialization;
let binding;

async function compileWasmResponse(response) {
  const contentType = (response.headers.get("Content-Type") ?? "").split(";")[0].trim().toLowerCase();
  try {
    if (contentType === "application/wasm") {
      return await WebAssembly.compileStreaming(response);
    }
    return await WebAssembly.compile(await response.arrayBuffer());
  } catch {
    throw new SdkError("unsupported_operation");
  }
}

async function compileOpenFood(input) {
  if (input instanceof WebAssembly.Module) return input;
  if (input instanceof ArrayBuffer || ArrayBuffer.isView(input)) {
    try {
      return await WebAssembly.compile(input);
    } catch {
      throw new SdkError("unsupported_operation");
    }
  }
  const isFetchInput = input === undefined || input instanceof URL ||
    (typeof Request === "function" && input instanceof Request) ||
    (typeof Response === "function" && input instanceof Response);
  if (!isFetchInput) throw new SdkError("invalid_request");
  const location = input ?? new URL("./wasm/openfood_javascript_bg.wasm", import.meta.url);
  const response = location instanceof Response ? location : await fetch(location);
  if (!response.ok) throw new SdkError("network");
  return compileWasmResponse(response);
}

/** Initialize the packaged WebAssembly runtime in the current browser context. */
export function initializeOpenFood(moduleOrPath) {
  initialization ??= compileOpenFood(moduleOrPath)
    .then((module) => {
      const exports = new Set(WebAssembly.Module.exports(module).map(({ name }) => name));
      if (!exports.has("openfoodAbiVersion") || !exports.has("__wbindgen_start")) {
        throw new SdkError("unsupported_operation");
      }
      return module;
    })
    .catch((error) => {
      initialization = undefined;
      throw error instanceof SdkError ? error : new SdkError("network");
    })
    .then(async (module) => {
      try {
        await initialize({ module_or_path: module });
        if (wasm.openfoodAbiVersion() !== 1) throw new SdkError("unsupported_operation");
        binding = { ...wasm, requiresCancellation: true };
      } catch {
        // Once instantiation begins, wasm-bindgen can retain the instance even if startup fails.
        throw new SdkError("unsupported_operation");
      }
    });
  return initialization;
}

function nativeBinding() {
  if (binding === undefined) throw new SdkError("provider_unavailable");
  return binding;
}

export class OpenFoodClient extends CoreClient {
  constructor(options) { super(nativeBinding(), options); }
}

export function normalizeFoodJson(json) { return normalizeFood(nativeBinding(), json); }
export function convertUnit(amount, from, to) { return convert(nativeBinding(), amount, from, to); }
export function calculateNutrition(nutrition, amount, unit) {
  return calculate(nativeBinding(), nutrition, amount, unit);
}
