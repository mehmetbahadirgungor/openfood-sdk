import { WebProvider } from "openfood/browser";

export interface UsdaProxyOptions {
  readonly baseUrl: string;
}

export declare class UsdaProvider extends WebProvider {
  private constructor();
  static withProxy(options: UsdaProxyOptions): Promise<UsdaProvider>;
}
