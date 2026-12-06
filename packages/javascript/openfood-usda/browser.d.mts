import { WebProvider } from "openfood/browser";

export declare class UsdaProvider extends WebProvider {
  private constructor();
  static withProxy(options: { readonly baseUrl: string }): Promise<UsdaProvider>;
}
