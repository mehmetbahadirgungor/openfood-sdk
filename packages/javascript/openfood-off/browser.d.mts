import { WebProvider } from "openfood/browser";
import type { OpenFoodFactsProviderOptions } from "./options.mjs";

export type { OpenFoodFactsProviderOptions } from "./options.mjs";

export declare class OpenFoodFactsProvider extends WebProvider {
  private constructor();
  static create(options: OpenFoodFactsProviderOptions): Promise<OpenFoodFactsProvider>;
}
