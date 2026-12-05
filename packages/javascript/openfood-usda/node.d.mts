import { NativeProvider } from "openfood";

export interface UsdaProviderOptions {
  readonly apiKey: string;
}

export interface UsdaProxyOptions {
  readonly baseUrl: string;
}

export declare class UsdaProvider extends NativeProvider {
  constructor(options: UsdaProviderOptions);
  static withProxy(options: UsdaProxyOptions): UsdaProvider;
}
