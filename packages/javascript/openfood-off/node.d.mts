import { NativeProvider } from "openfood";

export type OpenFoodFactsProviderOptions = { readonly userAgent: string } & (
  | { readonly productBase?: never; readonly searchBase?: never }
  | { readonly productBase: string; readonly searchBase: string }
);

export declare class OpenFoodFactsProvider extends NativeProvider {
  constructor(options: OpenFoodFactsProviderOptions);
}
