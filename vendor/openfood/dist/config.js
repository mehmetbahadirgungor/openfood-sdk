import { encodeQueryOptions, SdkError } from "./models.js";
import { boolean, i32, integer, nonzeroU32, object, optional, strictRecord, strings, u32 } from "./models/wire.js";
const milliseconds = integer(0, Number.MAX_SAFE_INTEGER);
const duration = {
    read: milliseconds.read,
    write(value) {
        const millis = milliseconds.read(value);
        return { secs: Math.floor(millis / 1_000), nanos: (millis % 1_000) * 1_000_000 };
    },
};
const defaults = {
    read: (value) => value,
    write: (value) => encodeQueryOptions(value),
};
const quota = strictRecord({ maxAttempts: nonzeroU32, window: duration });
const retry = strictRecord({
    maxRetries: optional(u32),
    initialBackoff: optional(duration),
    maxBackoff: optional(duration),
});
const circuitBreaker = strictRecord({
    failureThreshold: optional(nonzeroU32),
    cooldown: optional(duration),
});
const resilience = strictRecord({
    timeout: optional(duration),
    retry: optional(retry),
    circuitBreaker: optional(circuitBreaker),
    rateLimit: optional(quota),
});
const logLevel = strings("none", "error", "warning", "info", "debug");
const cache = strictRecord({ enabled: optional(boolean), maxEntries: optional(nonzeroU32), ttl: optional(duration) });
const client = strictRecord({
    defaults: optional(defaults),
    maxConcurrentProviders: optional(nonzeroU32),
    cache: optional(cache),
    resilience: optional(resilience),
    logLevel: optional(logLevel),
});
const provider = strictRecord({
    enabled: optional(boolean), priority: optional(i32), defaults: optional(defaults),
    cacheTtl: optional(duration), resilience: optional(resilience), maxCacheTtl: optional(duration),
    quota: optional(quota),
});
function configJson(codec, settings) {
    if (settings === undefined)
        return undefined;
    try {
        return JSON.stringify(codec.write(settings));
    }
    catch {
        throw new SdkError("invalid_request");
    }
}
export function clientConfigJson(config, query) {
    if (config !== undefined) {
        let settings;
        try {
            settings = object(config);
        }
        catch {
            throw new SdkError("invalid_request");
        }
        if (query !== undefined && Object.prototype.hasOwnProperty.call(settings, "defaults") && settings.defaults !== undefined) {
            throw new SdkError("invalid_request");
        }
    }
    return configJson(client, query === undefined ? config : { ...config, defaults: query });
}
export function providerConfigJson(config) {
    return configJson(provider, config);
}
