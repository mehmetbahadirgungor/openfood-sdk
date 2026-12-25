/// <reference lib="esnext.disposable" />
import { decodeBatchResult, decodeFood, decodeLookupResult, decodeNutritionSet, decodeProviderInfo, decodeSdkError, decodeSearchResult, encodeNutrition, encodeProviderCapabilities, encodeQueryOptions, providerCapabilities, SdkError, Unit, } from "./models.js";
import { hostProvider, hostRanker } from "./host.js";
import { object } from "./models/wire.js";
import { clientConfigJson, providerConfigJson } from "./config.js";
const libraries = new WeakMap();
const modules = new WeakMap();
function requireObject(value) {
    if (value === null || typeof value !== "object" || Array.isArray(value)) {
        throw new SdkError("invalid_request");
    }
    return value;
}
function requireString(value) {
    if (typeof value !== "string")
        throw new SdkError("invalid_request");
    return value;
}
function requireFiniteNumber(value) {
    if (typeof value !== "number" || !Number.isFinite(value))
        throw new SdkError("invalid_request");
    return value;
}
function requireInteger32(value) {
    if (typeof value !== "number" || !Number.isInteger(value) || value < -0x8000_0000 || value > 0x7fff_ffff) {
        throw new SdkError("invalid_request");
    }
    return value;
}
function isAbortSignal(value) {
    if (typeof AbortSignal === "function" && value instanceof AbortSignal)
        return true;
    if (typeof value !== "object" || value === null)
        return false;
    if (Object.prototype.toString.call(value) !== "[object AbortSignal]")
        return false;
    const candidate = value;
    return typeof candidate.aborted === "boolean" &&
        typeof candidate.addEventListener === "function" &&
        typeof candidate.removeEventListener === "function";
}
function requireSignal(signal) {
    if (signal === undefined)
        return undefined;
    if (!isAbortSignal(signal))
        throw new SdkError("invalid_request");
    return signal;
}
function serializeConfiguration(configuration) {
    const input = requireObject(configuration);
    try {
        const json = JSON.stringify(input);
        if (typeof json !== "string")
            throw new SdkError("invalid_request");
        return json;
    }
    catch (error) {
        if (error instanceof SdkError)
            throw error;
        throw new SdkError("invalid_request");
    }
}
/** Registration descriptor for a trusted, independently installed native library. */
export class NativeProvider {
    id;
    #kind = "native";
    constructor(id, path, configuration) {
        this.id = id;
        void this.#kind;
        libraries.set(this, {
            library: requireString(path),
            configuration: serializeConfiguration(configuration),
        });
        requireString(id);
    }
}
/** Registration descriptor for a trusted, initialized browser provider module. */
export class WebProvider {
    id;
    #kind = "web";
    constructor(id, identify, open, configuration) {
        this.id = id;
        void this.#kind;
        requireString(id);
        if (typeof identify !== "function" || typeof open !== "function") {
            throw new SdkError("invalid_request");
        }
        modules.set(this, { identify, open, configuration: serializeConfiguration(configuration) });
    }
}
function nativeError(error) {
    if (error instanceof SdkError)
        return error;
    try {
        if (error instanceof Error)
            return decodeSdkError(JSON.parse(error.message));
    }
    catch {
        // Unexpected native failures carry no stable SDK payload.
    }
    return new SdkError("parse");
}
function native(call) {
    try {
        return call();
    }
    catch (error) {
        throw nativeError(error);
    }
}
function queryOptions(options) {
    try {
        return JSON.stringify(encodeQueryOptions(options));
    }
    catch {
        throw new SdkError("invalid_request");
    }
}
const CLIENT_OPTION_KEYS = new Set(["config", "defaultOptions", "providers", "ranker"]);
export class CoreClient {
    #native;
    #binding;
    #providers = new Map();
    #inFlight = new Set();
    // Keep the callback alive for the client. The native adapter holds a weak reference.
    #ranker;
    #closing;
    #closed = false;
    #freed = false;
    constructor(binding, options = {}) {
        const rawOptions = options === undefined ? {} : requireObject(options);
        for (const key of Object.keys(rawOptions)) {
            if (!CLIENT_OPTION_KEYS.has(key))
                throw new SdkError("invalid_request");
        }
        const { config, defaultOptions, providers, ranker } = rawOptions;
        if (ranker !== undefined && typeof ranker !== "function")
            throw new SdkError("invalid_request");
        if (providers !== undefined) {
            if (typeof providers === "string" || providers === null || typeof providers !== "object" ||
                typeof providers[Symbol.iterator] !== "function") {
                throw new SdkError("invalid_request");
            }
        }
        this.#binding = binding;
        this.#ranker = ranker;
        const rankerCallback = this.#ranker === undefined ? undefined : hostRanker(this.#ranker);
        const configuration = clientConfigJson(config, defaultOptions);
        this.#native = native(() => new binding.Client(configuration, rankerCallback));
        const registeredIds = [];
        try {
            for (const provider of providers ?? []) {
                this.registerProvider(provider);
                registeredIds.push(provider.id);
            }
        }
        catch (error) {
            for (let i = registeredIds.length - 1; i >= 0; i -= 1) {
                try {
                    this.removeProvider(registeredIds[i]);
                }
                catch {
                    // Best-effort rollback of already-registered providers.
                }
            }
            void this.close().catch(() => { });
            throw error;
        }
    }
    get lifecycle() {
        if (this.#freed)
            return "closed";
        return this.#native.lifecycle;
    }
    get providers() {
        if (this.#freed || this.#closed)
            return Object.freeze([]);
        return Object.freeze(JSON.parse(native(() => this.#native.providersJson())).map(decodeProviderInfo));
    }
    getProvider(id) {
        const providerId = requireString(id);
        if (this.#freed || this.#closed)
            return null;
        const result = native(() => this.#native.getProviderJson(providerId));
        return result == null ? null : decodeProviderInfo(JSON.parse(result));
    }
    registerProvider(provider, config) {
        this.#ensureOpen();
        const providerObj = requireObject(provider);
        const id = requireString(providerObj.id);
        const policy = providerConfigJson(config);
        if (provider instanceof NativeProvider) {
            const installed = libraries.get(provider);
            if (installed === undefined)
                throw new SdkError("invalid_request");
            const register = this.#native.registerNative;
            if (register === undefined)
                throw new SdkError("unsupported_operation");
            native(() => register.call(this.#native, id, installed.library, installed.configuration, policy));
            return;
        }
        if (provider instanceof WebProvider) {
            const installed = modules.get(provider);
            if (installed === undefined)
                throw new SdkError("invalid_request");
            const register = this.#native.registerWeb;
            if (register === undefined)
                throw new SdkError("unsupported_operation");
            native(() => register.call(this.#native, id, installed.identify, installed.open, installed.configuration, policy));
            return;
        }
        const host = provider;
        for (const method of ["search", "getByBarcode", "getById", "getBatch"]) {
            const handler = host[method];
            if (handler !== undefined && typeof handler !== "function")
                throw new SdkError("invalid_request");
        }
        let capabilities;
        try {
            capabilities = JSON.stringify(encodeProviderCapabilities(providerCapabilities(host.capabilities)));
        }
        catch {
            throw new SdkError("invalid_request");
        }
        native(() => this.#native.registerHost(id, capabilities, hostProvider(host), policy));
        this.#providers.set(id, host);
    }
    removeProvider(id) {
        const providerId = requireString(id);
        this.#ensureOpen();
        native(() => this.#native.removeProvider(providerId));
        const removed = this.#providers.get(providerId);
        if (removed !== undefined) {
            // Rust can admit a registration after the call starts and invoke it after removal.
            for (const retained of this.#inFlight)
                retained.add(removed);
        }
        this.#providers.delete(providerId);
    }
    enableProvider(id) {
        const providerId = requireString(id);
        this.#ensureOpen();
        native(() => this.#native.enableProvider(providerId));
    }
    disableProvider(id) {
        const providerId = requireString(id);
        this.#ensureOpen();
        native(() => this.#native.disableProvider(providerId));
    }
    setProviderPriority(id, priority) {
        const providerId = requireString(id);
        const validPriority = requireInteger32(priority);
        this.#ensureOpen();
        native(() => this.#native.setProviderPriority(providerId, validPriority));
    }
    clearCache() {
        this.#ensureOpen();
        native(() => this.#native.clearCache());
    }
    async search(query, requestOptions = {}) {
        const validQuery = requireString(query);
        const raw = requireObject(requestOptions);
        const { signal: rawSignal, ...options } = raw;
        const signal = requireSignal(rawSignal);
        const settings = queryOptions(options);
        this.#ensureOpen();
        const page = await this.#operate(signal, (token) => this.#native.search(validQuery, settings, token));
        return this.#page(page, signal);
    }
    async getByBarcode(code, requestOptions = {}) {
        const validCode = requireString(code);
        const raw = requireObject(requestOptions);
        const { signal: rawSignal, ...options } = raw;
        const signal = requireSignal(rawSignal);
        const settings = queryOptions(options);
        this.#ensureOpen();
        return this.#lookup(await this.#operate(signal, (token) => this.#native.getByBarcode(validCode, settings, token)));
    }
    async getById(id, requestOptions) {
        const validId = requireString(id);
        const raw = requireObject(requestOptions);
        const { provider: rawProvider, signal: rawSignal, ...options } = raw;
        const provider = requireString(rawProvider);
        const signal = requireSignal(rawSignal);
        const settings = queryOptions(options);
        this.#ensureOpen();
        return this.#lookup(await this.#operate(signal, (token) => this.#native.getById(provider, validId, settings, token)));
    }
    async getBatch(ids, requestOptions) {
        if (typeof ids === "string" || ids === null || typeof ids !== "object" ||
            typeof ids[Symbol.iterator] !== "function") {
            throw new SdkError("invalid_request");
        }
        const inputs = Array.from(ids);
        for (const item of inputs)
            requireString(item);
        const raw = requireObject(requestOptions);
        const { provider: rawProvider, signal: rawSignal, ...options } = raw;
        const provider = requireString(rawProvider);
        const signal = requireSignal(rawSignal);
        const settings = queryOptions(options);
        this.#ensureOpen();
        const json = await this.#operate(signal, (token) => this.#native.getBatch(provider, inputs, settings, token));
        const data = object(JSON.parse(json));
        return Object.freeze({ ...decodeBatchResult(data), isPartial: data.is_partial === true });
    }
    close() {
        this.#closing ??= (async () => {
            this.#closed = true;
            try {
                await this.#native.close();
            }
            catch (error) {
                throw nativeError(error);
            }
            finally {
                this.#providers.clear();
                this.#ranker = undefined;
                this.#releaseNative();
            }
        })();
        return this.#closing;
    }
    #ensureOpen() {
        if (this.#freed || this.#closed)
            throw new SdkError("client_closed");
    }
    #releaseNative() {
        if (this.#closed && !this.#freed && this.#inFlight.size === 0) {
            this.#freed = true;
            this.#native.free?.();
        }
    }
    #page(page, signal) {
        let data;
        let decoded;
        try {
            data = object(JSON.parse(native(() => page.resultJson)));
            decoded = decodeSearchResult(data);
        }
        catch (error) {
            page.free?.();
            throw error;
        }
        const isPartial = data.is_partial === true;
        if (!decoded.hasNextPage) {
            page.free?.();
            return Object.freeze({
                ...decoded,
                isPartial,
                nextPage: async (nextSignal) => {
                    requireSignal(nextSignal);
                    return null;
                },
            });
        }
        let exhausted = false;
        return Object.freeze({
            ...decoded,
            isPartial,
            nextPage: async (nextSignal = signal) => {
                const validSignal = requireSignal(nextSignal);
                if (exhausted)
                    return null;
                const next = await this.#operate(validSignal, (token) => page.nextPage(token));
                if (next == null) {
                    exhausted = true;
                    page.free?.();
                    return null;
                }
                return this.#page(next, validSignal);
            },
        });
    }
    #lookup(json) {
        const data = object(JSON.parse(json));
        return Object.freeze({ ...decodeLookupResult(data), isPartial: data.is_partial === true });
    }
    async #operate(signal, call) {
        this.#ensureOpen();
        // A private dependent signal receives real aborts even if a caller's listener
        // stops propagation on the original signal.
        const observed = signal === undefined ? undefined : AbortSignal.any([signal]);
        const token = observed === undefined && this.#binding.requiresCancellation !== true
            ? undefined : new this.#binding.Cancellation();
        const cancel = () => token?.cancel();
        const retained = new Set();
        this.#inFlight.add(retained);
        try {
            if (observed?.aborted === true)
                cancel();
            else
                observed?.addEventListener("abort", cancel, { once: true });
            return await call(token);
        }
        catch (error) {
            throw nativeError(error);
        }
        finally {
            observed?.removeEventListener("abort", cancel);
            cancel();
            token?.free?.();
            this.#inFlight.delete(retained);
            this.#releaseNative();
        }
    }
}
if (typeof Symbol.asyncDispose === "symbol") {
    Object.defineProperty(CoreClient.prototype, Symbol.asyncDispose, {
        value() {
            return this.close();
        },
        configurable: true,
        writable: true,
    });
}
export function normalizeFood(binding, json) {
    const validJson = requireString(json);
    return decodeFood(JSON.parse(native(() => binding.normalizeFoodJson(validJson))));
}
export function convert(binding, amount, from, to) {
    const validAmount = requireFiniteNumber(amount);
    if (!(from instanceof Unit) || !(to instanceof Unit))
        throw new SdkError("invalid_request");
    return native(() => binding.convertUnit(validAmount, from.code, to.code));
}
export function calculate(binding, nutrition, amount, unit) {
    const validAmount = requireFiniteNumber(amount);
    if (!(unit instanceof Unit))
        throw new SdkError("invalid_request");
    let encoded;
    try {
        encoded = JSON.stringify(encodeNutrition(requireObject(nutrition)));
    }
    catch (error) {
        if (error instanceof SdkError)
            throw error;
        throw new SdkError("invalid_request");
    }
    return decodeNutritionSet(JSON.parse(native(() => binding.calculateNutrition(encoded, validAmount, unit.code))));
}
