import { type QueryOptions } from "./models.js";
import { type Codec, type Decoded } from "./models/wire.js";
declare const quota: Codec<{
    readonly maxAttempts: number;
    readonly window: number;
} & {}>;
declare const retry: Codec<{} & {
    readonly maxRetries?: number | null;
    readonly initialBackoff?: number | null;
    readonly maxBackoff?: number | null;
}>;
declare const circuitBreaker: Codec<{} & {
    readonly failureThreshold?: number | null;
    readonly cooldown?: number | null;
}>;
declare const resilience: Codec<{} & {
    readonly timeout?: number | null;
    readonly retry?: ({} & {
        readonly maxRetries?: number | null;
        readonly initialBackoff?: number | null;
        readonly maxBackoff?: number | null;
    }) | null;
    readonly circuitBreaker?: ({} & {
        readonly failureThreshold?: number | null;
        readonly cooldown?: number | null;
    }) | null;
    readonly rateLimit?: ({
        readonly maxAttempts: number;
        readonly window: number;
    } & {}) | null;
}>;
declare const logLevel: Codec<"none" | "error" | "warning" | "info" | "debug">;
declare const cache: Codec<{} & {
    readonly enabled?: boolean | null;
    readonly maxEntries?: number | null;
    readonly ttl?: number | null;
}>;
declare const client: Codec<{} & {
    readonly defaults?: ({} & {
        readonly providers?: readonly string[] | null;
        readonly profile?: "basic" | "custom" | "product" | "full" | "nutrition" | null;
        readonly fields?: readonly ("media" | "description" | "brands" | "manufacturer" | "categories" | "tags" | "nutrition" | "servings" | "ingredients" | "allergens" | "additives" | "packaging" | "localization" | "food_type")[] | null;
        readonly nutrients?: readonly string[] | null;
        readonly includeExtensions?: boolean | null;
        readonly includeRawData?: boolean | null;
        readonly pageSize?: number | null;
        readonly language?: string | null;
        readonly languageFallback?: "none" | "original" | null;
        readonly fallbackLanguages?: readonly string[] | null;
        readonly country?: string | null;
        readonly filters?: ({} & {
            readonly brand?: string | null;
            readonly category?: string | null;
            readonly country?: string | null;
        }) | null;
        readonly ranking?: "none" | "default" | "custom" | "provider_priority" | "relevance" | "data_completeness" | null;
        readonly providerPriorities?: Readonly<Record<string, number>> | null;
        readonly deduplicate?: boolean | null;
        readonly bypassCache?: boolean | null;
        readonly fallback?: ({
            readonly enabled: boolean;
        } & {
            readonly providers?: readonly string[] | null;
            readonly triggers?: readonly ("network" | "timeout" | "rate_limit" | "provider_unavailable" | "authentication" | "unsupported_operation" | "parse")[] | null;
            readonly maxAttempts?: number | null;
        }) | null;
    }) | null;
    readonly maxConcurrentProviders?: number | null;
    readonly cache?: ({} & {
        readonly enabled?: boolean | null;
        readonly maxEntries?: number | null;
        readonly ttl?: number | null;
    }) | null;
    readonly resilience?: ({} & {
        readonly timeout?: number | null;
        readonly retry?: ({} & {
            readonly maxRetries?: number | null;
            readonly initialBackoff?: number | null;
            readonly maxBackoff?: number | null;
        }) | null;
        readonly circuitBreaker?: ({} & {
            readonly failureThreshold?: number | null;
            readonly cooldown?: number | null;
        }) | null;
        readonly rateLimit?: ({
            readonly maxAttempts: number;
            readonly window: number;
        } & {}) | null;
    }) | null;
    readonly logLevel?: "none" | "error" | "warning" | "info" | "debug" | null;
}>;
declare const provider: Codec<{} & {
    readonly enabled?: boolean | null;
    readonly priority?: number | null;
    readonly defaults?: ({} & {
        readonly providers?: readonly string[] | null;
        readonly profile?: "basic" | "custom" | "product" | "full" | "nutrition" | null;
        readonly fields?: readonly ("media" | "description" | "brands" | "manufacturer" | "categories" | "tags" | "nutrition" | "servings" | "ingredients" | "allergens" | "additives" | "packaging" | "localization" | "food_type")[] | null;
        readonly nutrients?: readonly string[] | null;
        readonly includeExtensions?: boolean | null;
        readonly includeRawData?: boolean | null;
        readonly pageSize?: number | null;
        readonly language?: string | null;
        readonly languageFallback?: "none" | "original" | null;
        readonly fallbackLanguages?: readonly string[] | null;
        readonly country?: string | null;
        readonly filters?: ({} & {
            readonly brand?: string | null;
            readonly category?: string | null;
            readonly country?: string | null;
        }) | null;
        readonly ranking?: "none" | "default" | "custom" | "provider_priority" | "relevance" | "data_completeness" | null;
        readonly providerPriorities?: Readonly<Record<string, number>> | null;
        readonly deduplicate?: boolean | null;
        readonly bypassCache?: boolean | null;
        readonly fallback?: ({
            readonly enabled: boolean;
        } & {
            readonly providers?: readonly string[] | null;
            readonly triggers?: readonly ("network" | "timeout" | "rate_limit" | "provider_unavailable" | "authentication" | "unsupported_operation" | "parse")[] | null;
            readonly maxAttempts?: number | null;
        }) | null;
    }) | null;
    readonly cacheTtl?: number | null;
    readonly resilience?: ({} & {
        readonly timeout?: number | null;
        readonly retry?: ({} & {
            readonly maxRetries?: number | null;
            readonly initialBackoff?: number | null;
            readonly maxBackoff?: number | null;
        }) | null;
        readonly circuitBreaker?: ({} & {
            readonly failureThreshold?: number | null;
            readonly cooldown?: number | null;
        }) | null;
        readonly rateLimit?: ({
            readonly maxAttempts: number;
            readonly window: number;
        } & {}) | null;
    }) | null;
    readonly maxCacheTtl?: number | null;
    readonly quota?: ({
        readonly maxAttempts: number;
        readonly window: number;
    } & {}) | null;
}>;
/** Policy durations are specified in milliseconds. */
export type ClientConfig = Decoded<typeof client>;
/** Policy durations are specified in milliseconds. Source limits apply to custom providers. */
export type ProviderConfig = Decoded<typeof provider>;
export type LogLevel = Decoded<typeof logLevel>;
export type CacheConfig = Decoded<typeof cache>;
export type ResilienceConfig = Decoded<typeof resilience>;
export type RetryConfig = Decoded<typeof retry>;
export type CircuitBreakerConfig = Decoded<typeof circuitBreaker>;
export type RateLimit = Decoded<typeof quota>;
export declare function clientConfigJson(config: ClientConfig | undefined, query: QueryOptions | undefined): string | undefined;
export declare function providerConfigJson(config: ProviderConfig | undefined): string | undefined;
export {};
