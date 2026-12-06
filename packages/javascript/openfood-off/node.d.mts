import { NativeProvider } from "openfood";
import type { OpenFoodFactsProviderOptions } from "./options.mjs";

export type { OpenFoodFactsProviderOptions } from "./options.mjs";

export declare class OpenFoodFactsProvider extends NativeProvider {
  constructor(options: OpenFoodFactsProviderOptions);
}
