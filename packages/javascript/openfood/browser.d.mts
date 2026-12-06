import { CoreClient, type ClientOptions } from "./dist/client.js";
import type { Food, Nutrition, NutritionSet, Unit } from "./dist/models.js";

export * from "./dist/models.js";
export { WebProvider } from "./dist/client.js";
export type { Batch, ClientLifecycle, ClientOptions, Lookup, ProviderLookupOptions, RequestOptions, SearchPage } from "./dist/client.js";
export type { CacheConfig, ClientConfig, LogLevel, ProviderConfig, RateLimit, ResilienceConfig } from "./dist/config.js";
export type { FoodProvider, FoodRanker, ProviderBarcodeResult, ProviderRequestOptions, ProviderSearchPage, ProviderSearchRequest, RankingCandidate, RankingRequest } from "./dist/host.js";

export declare function initializeOpenFood(moduleOrPath?: URL | Request | Response | BufferSource | WebAssembly.Module): Promise<void>;
export declare class OpenFoodClient extends CoreClient {
  constructor(options?: ClientOptions);
}
export declare function normalizeFoodJson(json: string): Food;
export declare function convertUnit(amount: number, from: Unit, to: Unit): number;
export declare function calculateNutrition(nutrition: Nutrition, amount: number, unit: Unit): NutritionSet;
