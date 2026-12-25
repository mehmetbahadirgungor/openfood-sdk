import { SdkError, type BatchItem, type Food, type QueryOptions, type ProviderFeatures, type SearchFilters } from "./models.js";
type MaybePromise<T> = T | PromiseLike<T>;
export interface ProviderRequestOptions {
    readonly query: QueryOptions;
    readonly signal: AbortSignal;
}
export interface ProviderSearchRequest {
    readonly query: string;
    readonly pageSize: number;
    readonly cursor?: string;
    readonly filters: SearchFilters;
}
export interface ProviderBarcodeResult {
    readonly foods: readonly Food[];
    readonly partialError?: SdkError;
}
export interface ProviderSearchPage extends ProviderBarcodeResult {
    readonly totalCount?: bigint;
    readonly nextCursor?: string;
}
/** Application-owned source with the operations declared in capabilities. */
export interface FoodProvider {
    readonly id: string;
    readonly capabilities: ProviderFeatures;
    search?(request: ProviderSearchRequest, options: ProviderRequestOptions): MaybePromise<ProviderSearchPage>;
    getByBarcode?(gtin: string, options: ProviderRequestOptions): MaybePromise<ProviderBarcodeResult>;
    getById?(id: string, options: ProviderRequestOptions): MaybePromise<Food | null>;
    getBatch?(ids: readonly string[], options: ProviderRequestOptions): MaybePromise<readonly BatchItem[]>;
}
export interface RankingCandidate {
    readonly food: Food;
    readonly priority: number;
}
export interface RankingRequest {
    readonly query: string;
    readonly candidates: readonly RankingCandidate[];
    readonly signal: AbortSignal;
}
/** Return a signed 64-bit score for each projected candidate, in input order. */
export type FoodRanker = (request: RankingRequest) => MaybePromise<Iterable<bigint>>;
export interface NativeCancellation {
    readonly cancelled: boolean;
    cancel(): void;
    free?(): void;
    whenCancelled(): Promise<void>;
}
export type HostCallback = (request: string, cancellation: NativeCancellation) => Promise<string>;
export declare function hostProvider(provider: FoodProvider): HostCallback;
export declare function hostRanker(ranker: FoodRanker): HostCallback;
export {};
