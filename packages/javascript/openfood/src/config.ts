import { encodeQueryOptions, SdkError, type QueryOptions } from "./models.js";
import { boolean, i32, integer, nonzeroU32, optional, record, strings, u32, type Codec, type Decoded } from "./models/wire.js";

const milliseconds = integer(0, Number.MAX_SAFE_INTEGER);
const duration: Codec<number> = {
  read: milliseconds.read,
  write(value) {
    const millis = milliseconds.read(value);
    return { secs: Math.floor(millis / 1_000), nanos: (millis % 1_000) * 1_000_000 };
  },
};

const defaults: Codec<QueryOptions> = {
  read: (value) => value as QueryOptions,
  write: (value) => encodeQueryOptions(value as QueryOptions),
};
const quota = record({ maxAttempts: nonzeroU32, window: duration });
const resilience = record({
  timeout: optional(duration),
  retry: optional(record({
    maxRetries: optional(u32), initialBackoff: optional(duration), maxBackoff: optional(duration),
  })),
  circuitBreaker: optional(record({ failureThreshold: optional(nonzeroU32), cooldown: optional(duration) })),
  rateLimit: optional(quota),
});
const logLevel = strings("none", "error", "warning", "info", "debug");
const cache = record({ enabled: optional(boolean), maxEntries: optional(nonzeroU32), ttl: optional(duration) });
const client = record({
  defaults: optional(defaults),
  maxConcurrentProviders: optional(nonzeroU32),
  cache: optional(cache),
  resilience: optional(resilience),
  logLevel: optional(logLevel),
});
const provider = record({
  enabled: optional(boolean), priority: optional(i32), defaults: optional(defaults),
  cacheTtl: optional(duration), resilience: optional(resilience), maxCacheTtl: optional(duration),
  quota: optional(quota),
});

/** Policy durations are specified in milliseconds. */
export type ClientConfig = Decoded<typeof client>;
/** Policy durations are specified in milliseconds. Source limits apply to custom providers. */
export type ProviderConfig = Decoded<typeof provider>;
export type LogLevel = Decoded<typeof logLevel>;
export type CacheConfig = Decoded<typeof cache>;
export type ResilienceConfig = Decoded<typeof resilience>;
export type RateLimit = Decoded<typeof quota>;

function configJson<T>(codec: Codec<T>, settings: T | undefined): string | undefined {
  if (settings === undefined) return undefined;
  try {
    return JSON.stringify(codec.write(settings));
  } catch {
    throw new SdkError("invalid_request");
  }
}

export function clientConfigJson(config: ClientConfig | undefined, query: QueryOptions | undefined): string | undefined {
  return configJson(client, query === undefined ? config : { ...config, defaults: query });
}

export function providerConfigJson(config: ProviderConfig | undefined): string | undefined {
  return configJson(provider, config);
}
