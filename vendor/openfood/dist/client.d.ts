import { Unit, type BatchResult, type Food, type LookupResult, type Nutrition, type NutritionSet, type ProviderInfo, type QueryOptions, type SearchResult } from "./models.js";
import { type FoodProvider, type FoodRanker, type HostCallback, type NativeCancellation } from "./host.js";
import { type ClientConfig, type ProviderConfig } from "./config.js";
export type ClientLifecycle = "created" | "active" | "closing" | "closed";
export type ClientProvider = FoodProvider | NativeProvider | WebProvider;
export type RequestOptions = QueryOptions & {
    readonly signal?: AbortSignal;
};
export type ProviderLookupOptions = RequestOptions & {
    readonly provider: string;
};
export type SearchPage = SearchResult & {
    readonly isPartial: boolean;
    nextPage(signal?: AbortSignal): Promise<SearchPage | null>;
};
export type Lookup = LookupResult & {
    readonly isPartial: boolean;
};
export type Batch = BatchResult & {
    readonly isPartial: boolean;
};
export interface ClientOptions<P extends ClientProvider = ClientProvider> {
    readonly config?: ClientConfig;
    readonly defaultOptions?: QueryOptions;
    readonly providers?: Iterable<P>;
    readonly ranker?: FoodRanker;
}
interface NativeSearchPage {
    readonly resultJson: string;
    nextPage(token?: NativeCancellation): Promise<NativeSearchPage | null | undefined>;
    free?(): void;
}
interface NativeClient {
    readonly lifecycle: ClientLifecycle;
    close(): Promise<void>;
    free?(): void;
    registerHost(id: string, capabilities: string, callback: HostCallback, policy?: string): void;
    registerNative?(id: string, library: string, configuration: string, policy?: string): void;
    registerWeb?(id: string, identify: () => string, open: (configuration: string) => unknown, configuration: string, policy?: string): void;
    removeProvider(id: string): void;
    enableProvider(id: string): void;
    disableProvider(id: string): void;
    setProviderPriority(id: string, priority: number): void;
    getProviderJson(id: string): string | null | undefined;
    providersJson(): string;
    clearCache(): void;
    search(query: string, options?: string, token?: NativeCancellation): Promise<NativeSearchPage>;
    getByBarcode(code: string, options?: string, token?: NativeCancellation): Promise<string>;
    getById(provider: string, id: string, options?: string, token?: NativeCancellation): Promise<string>;
    getBatch(provider: string, ids: string[], options?: string, token?: NativeCancellation): Promise<string>;
}
export interface NativeBinding {
    readonly Client: new (configuration?: string, ranker?: HostCallback) => NativeClient;
    readonly Cancellation: new () => NativeCancellation;
    readonly requiresCancellation?: boolean;
    normalizeFoodJson(json: string): string;
    convertUnit(amount: number, from: string, to: string): number;
    calculateNutrition(nutrition: string, amount: number, unit: string): string;
}
/** Registration descriptor for a trusted, independently installed native library. */
export declare class NativeProvider {
    #private;
    readonly id: string;
    constructor(id: string, path: string, configuration: Readonly<Record<string, unknown>>);
}
/** Registration descriptor for a trusted, initialized browser provider module. */
export declare class WebProvider {
    #private;
    readonly id: string;
    constructor(id: string, identify: () => string, open: (configuration: string) => unknown, configuration: Readonly<Record<string, unknown>>);
}
export declare class CoreClient<P extends ClientProvider = ClientProvider> {
    #private;
    [Symbol.asyncDispose]: () => Promise<void>;
    constructor(binding: NativeBinding, options?: ClientOptions<P>);
    get lifecycle(): ClientLifecycle;
    get providers(): readonly ProviderInfo[];
    getProvider(id: string): ProviderInfo | null;
    registerProvider(provider: P, config?: ProviderConfig): void;
    removeProvider(id: string): void;
    enableProvider(id: string): void;
    disableProvider(id: string): void;
    setProviderPriority(id: string, priority: number): void;
    clearCache(): void;
    search(query: string, requestOptions?: RequestOptions): Promise<SearchPage>;
    getByBarcode(code: string, requestOptions?: RequestOptions): Promise<Lookup>;
    getById(id: string, requestOptions: ProviderLookupOptions): Promise<Lookup>;
    getBatch(ids: Iterable<string>, requestOptions: ProviderLookupOptions): Promise<Batch>;
    close(): Promise<void>;
}
export declare function normalizeFood(binding: NativeBinding, json: string): Food;
export declare function convert(binding: NativeBinding, amount: number, from: Unit, to: Unit): number;
export declare function calculate(binding: NativeBinding, nutrition: Nutrition, amount: number, unit: Unit): NutritionSet;
export {};
