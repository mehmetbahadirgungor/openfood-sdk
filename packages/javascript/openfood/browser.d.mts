/// <reference lib="esnext.disposable" />
import { CoreClient, type ClientOptions as CoreClientOptions } from "./dist/client.js";
import type { FoodProvider } from "./dist/host.js";
import type { Food, Nutrition, NutritionSet, Unit } from "./dist/models.js";

export {
  encodeFood, getNutrient, nutrientIds, per100g, per100ml, perServing, providerCapabilities,
  SdkError, serving, standardNutrients, Unit,
} from "./dist/models.js";
export type {
  Allergens, BatchItem, BatchItemOutcome, BatchResult, DataProfile, ErrorCode, ErrorDetails,
  FallbackConfig, FallbackTrigger, FilterCapabilities, Food, FoodField, FoodGroup, FoodIdentity,
  FoodImage, FoodType, Ingredients, InvalidRequestReason, JsonValue, LanguageFallback,
  Localization, LocalizationCapabilities, LocalizedFood, LookupResult, NutrientAmount,
  NutrientQualifier, NutrientValueKind, Nutrition, NutritionBasis, NutritionSet, NutritionSource,
  Packaging, PreparationState, Provenance, ProviderCapabilities, ProviderFeatures, ProviderInfo,
  ProviderOutcome, ProviderRestrictions, ProviderResult, ProviderStatus, QueryOptions,
  RankingStrategy, SearchFilters, SearchResult, Serving, StandardNutrientId,
} from "./dist/models.js";
export { WebProvider } from "./dist/client.js";
export type { Batch, ClientLifecycle, Lookup, ProviderLookupOptions, RequestOptions, SearchPage } from "./dist/client.js";
export type {
  CacheConfig, CircuitBreakerConfig, ClientConfig, LogLevel, ProviderConfig, RateLimit,
  ResilienceConfig, RetryConfig,
} from "./dist/config.js";
export type { FoodProvider, FoodRanker, ProviderBarcodeResult, ProviderRequestOptions, ProviderSearchPage, ProviderSearchRequest, RankingCandidate, RankingRequest } from "./dist/host.js";

export type BrowserProvider = FoodProvider | import("./dist/client.js").WebProvider;
export type ClientOptions = CoreClientOptions<BrowserProvider>;

export declare function initializeOpenFood(moduleOrPath?: URL | Request | Response | BufferSource | WebAssembly.Module): Promise<void>;
export declare class OpenFoodClient extends CoreClient<BrowserProvider> {
  constructor(options?: ClientOptions);
}
export declare function normalizeFoodJson(json: string): Food;
export declare function convertUnit(amount: number, from: Unit, to: Unit): number;
export declare function calculateNutrition(nutrition: Nutrition, amount: number, unit: Unit): NutritionSet;
