export type OpenFoodFactsProviderOptions = { readonly userAgent: string } & (
  | { readonly productBase?: never; readonly searchBase?: never }
  | { readonly productBase: string; readonly searchBase: string }
);
