/// <reference lib="esnext.disposable" />
import {
  decodeBatchResult, decodeFood, decodeLookupResult, decodeNutritionSet, decodeProviderInfo,
  decodeSdkError, decodeSearchResult, encodeNutrition, encodeProviderCapabilities, encodeQueryOptions,
  providerCapabilities, SdkError, Unit,
  type BatchResult, type Food, type LookupResult, type Nutrition, type NutritionSet, type ProviderInfo,
  type QueryOptions, type SearchResult,
} from "./models.js";
import { hostProvider, hostRanker, type FoodProvider, type FoodRanker, type HostCallback, type NativeCancellation } from "./host.js";
import { object } from "./models/wire.js";
import { clientConfigJson, providerConfigJson, type ClientConfig, type ProviderConfig } from "./config.js";

export type ClientLifecycle = "created" | "active" | "closing" | "closed";
export type ClientProvider = FoodProvider | NativeProvider | WebProvider;
export type RequestOptions = QueryOptions & { readonly signal?: AbortSignal };
export type ProviderLookupOptions = RequestOptions & { readonly provider: string };
export type SearchPage = SearchResult & {
  readonly isPartial: boolean;
  nextPage(signal?: AbortSignal): Promise<SearchPage | null>;
};
export type Lookup = LookupResult & { readonly isPartial: boolean };
export type Batch = BatchResult & { readonly isPartial: boolean };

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

const libraries = new WeakMap<NativeProvider, { library: string; configuration: string }>();
const modules = new WeakMap<WebProvider, {
  identify: () => string;
  open: (configuration: string) => unknown;
  configuration: string;
}>();

function requireObject(value: unknown): Readonly<Record<string, unknown>> {
  if (value === null || typeof value !== "object" || Array.isArray(value)) {
    throw new SdkError("invalid_request");
  }
  return value as Readonly<Record<string, unknown>>;
}

function requireString(value: unknown): string {
  if (typeof value !== "string") throw new SdkError("invalid_request");
  return value;
}

function requireFiniteNumber(value: unknown): number {
  if (typeof value !== "number" || !Number.isFinite(value)) throw new SdkError("invalid_request");
  return value;
}

function requireInteger32(value: unknown): number {
  if (typeof value !== "number" || !Number.isInteger(value) || value < -0x8000_0000 || value > 0x7fff_ffff) {
    throw new SdkError("invalid_request");
  }
  return value;
}

function isAbortSignal(value: unknown): value is AbortSignal {
  if (typeof AbortSignal === "function" && value instanceof AbortSignal) return true;
  if (typeof value !== "object" || value === null) return false;
  if (Object.prototype.toString.call(value) !== "[object AbortSignal]") return false;
  const candidate = value as Record<string, unknown>;
  return typeof candidate.aborted === "boolean" &&
    typeof candidate.addEventListener === "function" &&
    typeof candidate.removeEventListener === "function";
}

function requireSignal(signal: unknown): AbortSignal | undefined {
  if (signal === undefined) return undefined;
  if (!isAbortSignal(signal)) throw new SdkError("invalid_request");
  return signal;
}

function serializeConfiguration(configuration: Readonly<Record<string, unknown>>): string {
  const input = requireObject(configuration);
  try {
    const json = JSON.stringify(input);
    if (typeof json !== "string") throw new SdkError("invalid_request");
    return json;
  } catch (error) {
    if (error instanceof SdkError) throw error;
    throw new SdkError("invalid_request");
  }
}

/** Registration descriptor for a trusted, independently installed native library. */
export class NativeProvider {
  readonly #kind = "native";

  constructor(readonly id: string, path: string, configuration: Readonly<Record<string, unknown>>) {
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
  readonly #kind = "web";

  constructor(
    readonly id: string,
    identify: () => string,
    open: (configuration: string) => unknown,
    configuration: Readonly<Record<string, unknown>>,
  ) {
    void this.#kind;
    requireString(id);
    if (typeof identify !== "function" || typeof open !== "function") {
      throw new SdkError("invalid_request");
    }
    modules.set(this, { identify, open, configuration: serializeConfiguration(configuration) });
  }
}

function nativeError(error: unknown): SdkError {
  if (error instanceof SdkError) return error;
  try {
    if (error instanceof Error) return decodeSdkError(JSON.parse(error.message));
  } catch {
    // Unexpected native failures carry no stable SDK payload.
  }
  return new SdkError("parse");
}

function native<T>(call: () => T): T {
  try {
    return call();
  } catch (error) {
    throw nativeError(error);
  }
}

function queryOptions(options: QueryOptions): string {
  try {
    return JSON.stringify(encodeQueryOptions(options));
  } catch {
    throw new SdkError("invalid_request");
  }
}

const CLIENT_OPTION_KEYS = new Set(["config", "defaultOptions", "providers", "ranker"]);

export class CoreClient<P extends ClientProvider = ClientProvider> {
  readonly #native: NativeClient;
  readonly #binding: NativeBinding;
  readonly #providers = new Map<string, FoodProvider>();
  readonly #inFlight = new Set<Set<FoodProvider>>();
  // Keep the callback alive for the client. The native adapter holds a weak reference.
  #ranker: FoodRanker | undefined;
  #closing: Promise<void> | undefined;
  #closed = false;
  #freed = false;
  declare [Symbol.asyncDispose]: () => Promise<void>;

  constructor(binding: NativeBinding, options: ClientOptions<P> = {}) {
    const rawOptions = options === undefined ? {} : requireObject(options);
    for (const key of Object.keys(rawOptions)) {
      if (!CLIENT_OPTION_KEYS.has(key)) throw new SdkError("invalid_request");
    }
    const { config, defaultOptions, providers, ranker } = rawOptions as ClientOptions<P>;
    if (ranker !== undefined && typeof ranker !== "function") throw new SdkError("invalid_request");
    if (providers !== undefined) {
      if (typeof providers === "string" || providers === null || typeof providers !== "object" ||
          typeof (providers as Iterable<P>)[Symbol.iterator] !== "function") {
        throw new SdkError("invalid_request");
      }
    }
    this.#binding = binding;
    this.#ranker = ranker;
    const rankerCallback = this.#ranker === undefined ? undefined : hostRanker(this.#ranker);
    const configuration = clientConfigJson(config, defaultOptions);
    this.#native = native(() => new binding.Client(configuration, rankerCallback));
    const registeredIds: string[] = [];
    try {
      for (const provider of providers ?? []) {
        this.registerProvider(provider);
        registeredIds.push(provider.id);
      }
    } catch (error) {
      for (let i = registeredIds.length - 1; i >= 0; i -= 1) {
        try {
          this.removeProvider(registeredIds[i]!);
        } catch {
          // Best-effort rollback of already-registered providers.
        }
      }
      void this.close().catch(() => {});
      throw error;
    }
  }

  get lifecycle(): ClientLifecycle {
    if (this.#freed) return "closed";
    return this.#native.lifecycle;
  }

  get providers(): readonly ProviderInfo[] {
    if (this.#freed || this.#closed) return Object.freeze([]);
    return Object.freeze((JSON.parse(native(() => this.#native.providersJson())) as unknown[]).map(decodeProviderInfo));
  }

  getProvider(id: string): ProviderInfo | null {
    const providerId = requireString(id);
    if (this.#freed || this.#closed) return null;
    const result = native(() => this.#native.getProviderJson(providerId));
    return result == null ? null : decodeProviderInfo(JSON.parse(result));
  }

  registerProvider(provider: P, config?: ProviderConfig): void {
    this.#ensureOpen();
    const providerObj = requireObject(provider);
    const id = requireString(providerObj.id);
    const policy = providerConfigJson(config);
    if (provider instanceof NativeProvider) {
      const installed = libraries.get(provider);
      if (installed === undefined) throw new SdkError("invalid_request");
      const register = this.#native.registerNative;
      if (register === undefined) throw new SdkError("unsupported_operation");
      native(() => register.call(this.#native, id, installed.library, installed.configuration, policy));
      return;
    }
    if (provider instanceof WebProvider) {
      const installed = modules.get(provider);
      if (installed === undefined) throw new SdkError("invalid_request");
      const register = this.#native.registerWeb;
      if (register === undefined) throw new SdkError("unsupported_operation");
      native(() => register.call(this.#native, id, installed.identify, installed.open, installed.configuration, policy));
      return;
    }
    const host = provider as FoodProvider;
    for (const method of ["search", "getByBarcode", "getById", "getBatch"] as const) {
      const handler = host[method];
      if (handler !== undefined && typeof handler !== "function") throw new SdkError("invalid_request");
    }
    let capabilities: string;
    try {
      capabilities = JSON.stringify(encodeProviderCapabilities(providerCapabilities(host.capabilities)));
    } catch {
      throw new SdkError("invalid_request");
    }
    native(() => this.#native.registerHost(id, capabilities, hostProvider(host), policy));
    this.#providers.set(id, host);
  }

  removeProvider(id: string): void {
    const providerId = requireString(id);
    this.#ensureOpen();
    native(() => this.#native.removeProvider(providerId));
    const removed = this.#providers.get(providerId);
    if (removed !== undefined) {
      // Rust can admit a registration after the call starts and invoke it after removal.
      for (const retained of this.#inFlight) retained.add(removed);
    }
    this.#providers.delete(providerId);
  }

  enableProvider(id: string): void {
    const providerId = requireString(id);
    this.#ensureOpen();
    native(() => this.#native.enableProvider(providerId));
  }

  disableProvider(id: string): void {
    const providerId = requireString(id);
    this.#ensureOpen();
    native(() => this.#native.disableProvider(providerId));
  }

  setProviderPriority(id: string, priority: number): void {
    const providerId = requireString(id);
    const validPriority = requireInteger32(priority);
    this.#ensureOpen();
    native(() => this.#native.setProviderPriority(providerId, validPriority));
  }

  clearCache(): void {
    this.#ensureOpen();
    native(() => this.#native.clearCache());
  }

  async search(query: string, requestOptions: RequestOptions = {}): Promise<SearchPage> {
    const validQuery = requireString(query);
    const raw = requireObject(requestOptions);
    const { signal: rawSignal, ...options } = raw as RequestOptions;
    const signal = requireSignal(rawSignal);
    const settings = queryOptions(options);
    this.#ensureOpen();
    const page = await this.#operate(signal, (token) => this.#native.search(validQuery, settings, token));
    return this.#page(page, signal);
  }

  async getByBarcode(code: string, requestOptions: RequestOptions = {}): Promise<Lookup> {
    const validCode = requireString(code);
    const raw = requireObject(requestOptions);
    const { signal: rawSignal, ...options } = raw as RequestOptions;
    const signal = requireSignal(rawSignal);
    const settings = queryOptions(options);
    this.#ensureOpen();
    return this.#lookup(await this.#operate(signal, (token) => this.#native.getByBarcode(validCode, settings, token)));
  }

  async getById(id: string, requestOptions: ProviderLookupOptions): Promise<Lookup> {
    const validId = requireString(id);
    const raw = requireObject(requestOptions);
    const { provider: rawProvider, signal: rawSignal, ...options } = raw as ProviderLookupOptions;
    const provider = requireString(rawProvider);
    const signal = requireSignal(rawSignal);
    const settings = queryOptions(options);
    this.#ensureOpen();
    return this.#lookup(await this.#operate(signal, (token) => this.#native.getById(provider, validId, settings, token)));
  }

  async getBatch(ids: Iterable<string>, requestOptions: ProviderLookupOptions): Promise<Batch> {
    if (typeof ids === "string" || ids === null || typeof ids !== "object" ||
        typeof ids[Symbol.iterator] !== "function") {
      throw new SdkError("invalid_request");
    }
    const inputs = Array.from(ids);
    for (const item of inputs) requireString(item);
    const raw = requireObject(requestOptions);
    const { provider: rawProvider, signal: rawSignal, ...options } = raw as ProviderLookupOptions;
    const provider = requireString(rawProvider);
    const signal = requireSignal(rawSignal);
    const settings = queryOptions(options);
    this.#ensureOpen();
    const json = await this.#operate(signal, (token) => this.#native.getBatch(provider, inputs, settings, token));
    const data = object(JSON.parse(json));
    return Object.freeze({ ...decodeBatchResult(data), isPartial: data.is_partial === true });
  }

  close(): Promise<void> {
    this.#closing ??= (async () => {
      this.#closed = true;
      try {
        await this.#native.close();
      } catch (error) {
        throw nativeError(error);
      } finally {
        this.#providers.clear();
        this.#ranker = undefined;
        this.#releaseNative();
      }
    })();
    return this.#closing;
  }

  #ensureOpen(): void {
    if (this.#freed || this.#closed) throw new SdkError("client_closed");
  }

  #releaseNative(): void {
    if (this.#closed && !this.#freed && this.#inFlight.size === 0) {
      this.#freed = true;
      this.#native.free?.();
    }
  }

  #page(page: NativeSearchPage, signal: AbortSignal | undefined): SearchPage {
    let data: Readonly<Record<string, unknown>>;
    let decoded: SearchResult;
    try {
      data = object(JSON.parse(native(() => page.resultJson)));
      decoded = decodeSearchResult(data);
    } catch (error) {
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
        if (exhausted) return null;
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

  #lookup(json: string): Lookup {
    const data = object(JSON.parse(json));
    return Object.freeze({ ...decodeLookupResult(data), isPartial: data.is_partial === true });
  }

  async #operate<T>(signal: AbortSignal | undefined, call: (token?: NativeCancellation) => Promise<T>): Promise<T> {
    this.#ensureOpen();
    // A private dependent signal receives real aborts even if a caller's listener
    // stops propagation on the original signal.
    const observed = signal === undefined ? undefined : AbortSignal.any([signal]);
    const token = observed === undefined && this.#binding.requiresCancellation !== true
      ? undefined : new this.#binding.Cancellation();
    const cancel = () => token?.cancel();
    const retained = new Set<FoodProvider>();
    this.#inFlight.add(retained);
    try {
      if (observed?.aborted === true) cancel();
      else observed?.addEventListener("abort", cancel, { once: true });
      return await call(token);
    } catch (error) {
      throw nativeError(error);
    } finally {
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
    value(this: CoreClient): Promise<void> {
      return this.close();
    },
    configurable: true,
    writable: true,
  });
}

export function normalizeFood(binding: NativeBinding, json: string): Food {
  const validJson = requireString(json);
  return decodeFood(JSON.parse(native(() => binding.normalizeFoodJson(validJson))));
}

export function convert(binding: NativeBinding, amount: number, from: Unit, to: Unit): number {
  const validAmount = requireFiniteNumber(amount);
  if (!(from instanceof Unit) || !(to instanceof Unit)) throw new SdkError("invalid_request");
  return native(() => binding.convertUnit(validAmount, from.code, to.code));
}

export function calculate(binding: NativeBinding, nutrition: Nutrition, amount: number, unit: Unit): NutritionSet {
  const validAmount = requireFiniteNumber(amount);
  if (!(unit instanceof Unit)) throw new SdkError("invalid_request");
  let encoded: string;
  try {
    encoded = JSON.stringify(encodeNutrition(requireObject(nutrition) as Nutrition));
  } catch (error) {
    if (error instanceof SdkError) throw error;
    throw new SdkError("invalid_request");
  }
  return decodeNutritionSet(JSON.parse(native(() => binding.calculateNutrition(encoded, validAmount, unit.code))));
}
