import {
  decodeBatchResult, decodeFood, decodeLookupResult, decodeNutritionSet, decodeProviderInfo,
  decodeSdkError, decodeSearchResult, encodeNutrition, encodeProviderCapabilities, encodeQueryOptions,
  providerCapabilities, SdkError,
  type BatchResult, type Food, type LookupResult, type Nutrition, type NutritionSet, type ProviderInfo,
  type QueryOptions, type SearchResult, type Unit,
} from "./models.js";
import { hostProvider, hostRanker, type FoodProvider, type FoodRanker, type HostCallback, type NativeCancellation } from "./host.js";
import { object } from "./models/wire.js";
import { clientConfigJson, providerConfigJson, type ClientConfig, type ProviderConfig } from "./config.js";

export type ClientLifecycle = "created" | "active" | "closing" | "closed";
export type RequestOptions = QueryOptions & { readonly signal?: AbortSignal };
export type ProviderLookupOptions = RequestOptions & { readonly provider: string };
export type SearchPage = SearchResult & {
  readonly isPartial: boolean;
  nextPage(signal?: AbortSignal): Promise<SearchPage | null>;
};
export type Lookup = LookupResult & { readonly isPartial: boolean };
export type Batch = BatchResult & { readonly isPartial: boolean };

export interface ClientOptions {
  readonly config?: ClientConfig;
  readonly defaultOptions?: QueryOptions;
  readonly providers?: Iterable<FoodProvider | NativeProvider | WebProvider>;
  readonly ranker?: FoodRanker;
}

interface NativeSearchPage {
  readonly resultJson: string;
  nextPage(token?: NativeCancellation): Promise<NativeSearchPage | null | undefined>;
}

interface NativeClient {
  readonly lifecycle: ClientLifecycle;
  close(): Promise<void>;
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

/** Registration descriptor for a trusted, independently installed native library. */
export class NativeProvider {
  constructor(readonly id: string, path: string, configuration: Readonly<Record<string, unknown>>) {
    libraries.set(this, { library: path, configuration: JSON.stringify(configuration) });
  }
}

/** Registration descriptor for a trusted, initialized browser provider module. */
export class WebProvider {
  constructor(
    readonly id: string,
    identify: () => string,
    open: (configuration: string) => unknown,
    configuration: Readonly<Record<string, unknown>>,
  ) {
    modules.set(this, { identify, open, configuration: JSON.stringify(configuration) });
  }
}

function nativeError(error: unknown): SdkError {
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

export class CoreClient {
  readonly #native: NativeClient;
  readonly #binding: NativeBinding;
  readonly #providers = new Map<string, FoodProvider>();
  readonly #inFlight = new Set<Set<FoodProvider>>();
  // Keep the callback alive for the client. The native adapter holds a weak reference.
  #ranker: FoodRanker | undefined;

  constructor(binding: NativeBinding, options: ClientOptions = {}) {
    this.#binding = binding;
    this.#ranker = options.ranker;
    const ranker = this.#ranker === undefined ? undefined : hostRanker(this.#ranker);
    const configuration = clientConfigJson(options.config, options.defaultOptions);
    this.#native = native(() => new binding.Client(configuration, ranker));
    for (const provider of options.providers ?? []) this.registerProvider(provider);
  }

  get lifecycle(): ClientLifecycle { return this.#native.lifecycle; }

  get providers(): readonly ProviderInfo[] {
    return Object.freeze((JSON.parse(native(() => this.#native.providersJson())) as unknown[]).map(decodeProviderInfo));
  }

  getProvider(id: string): ProviderInfo | null {
    const result = native(() => this.#native.getProviderJson(id));
    return result == null ? null : decodeProviderInfo(JSON.parse(result));
  }

  registerProvider(provider: FoodProvider | NativeProvider | WebProvider, config?: ProviderConfig): void {
    const id = provider.id;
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
    let capabilities: string;
    try {
      capabilities = JSON.stringify(encodeProviderCapabilities(providerCapabilities(provider.capabilities)));
    } catch {
      throw new SdkError("invalid_request");
    }
    native(() => this.#native.registerHost(id, capabilities, hostProvider(provider), policy));
    this.#providers.set(id, provider);
  }

  removeProvider(id: string): void {
    native(() => this.#native.removeProvider(id));
    const removed = this.#providers.get(id);
    if (removed !== undefined) {
      // Rust can admit a registration after the call starts and invoke it after removal.
      for (const retained of this.#inFlight) retained.add(removed);
    }
    this.#providers.delete(id);
  }

  enableProvider(id: string): void { native(() => this.#native.enableProvider(id)); }
  disableProvider(id: string): void { native(() => this.#native.disableProvider(id)); }
  setProviderPriority(id: string, priority: number): void {
    native(() => this.#native.setProviderPriority(id, priority));
  }
  clearCache(): void { native(() => this.#native.clearCache()); }

  async search(query: string, { signal, ...options }: RequestOptions = {}): Promise<SearchPage> {
    const settings = queryOptions(options);
    const page = await this.#operate(signal, (token) => this.#native.search(query, settings, token));
    return this.#page(page, signal);
  }

  async getByBarcode(code: string, { signal, ...options }: RequestOptions = {}): Promise<Lookup> {
    const settings = queryOptions(options);
    return this.#lookup(await this.#operate(signal, (token) => this.#native.getByBarcode(code, settings, token)));
  }

  async getById(id: string, { provider, signal, ...options }: ProviderLookupOptions): Promise<Lookup> {
    const settings = queryOptions(options);
    return this.#lookup(await this.#operate(signal, (token) => this.#native.getById(provider, id, settings, token)));
  }

  async getBatch(ids: Iterable<string>, { provider, signal, ...options }: ProviderLookupOptions): Promise<Batch> {
    const settings = queryOptions(options);
    const inputs = Array.from(ids);
    const json = await this.#operate(signal, (token) => this.#native.getBatch(provider, inputs, settings, token));
    const data = object(JSON.parse(json));
    return Object.freeze({ ...decodeBatchResult(data), isPartial: data.is_partial === true });
  }

  async close(): Promise<void> {
    try {
      await this.#native.close();
    } catch (error) {
      throw nativeError(error);
    }
    this.#providers.clear();
    this.#ranker = undefined;
  }

  #page(page: NativeSearchPage, signal: AbortSignal | undefined): SearchPage {
    const data = object(JSON.parse(native(() => page.resultJson)));
    return Object.freeze({
      ...decodeSearchResult(data),
      isPartial: data.is_partial === true,
      nextPage: async (nextSignal = signal) => {
        const next = await this.#operate(nextSignal, (token) => page.nextPage(token));
        return next == null ? null : this.#page(next, nextSignal);
      },
    });
  }

  #lookup(json: string): Lookup {
    const data = object(JSON.parse(json));
    return Object.freeze({ ...decodeLookupResult(data), isPartial: data.is_partial === true });
  }

  async #operate<T>(signal: AbortSignal | undefined, call: (token?: NativeCancellation) => Promise<T>): Promise<T> {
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
    }
  }
}

export function normalizeFood(binding: NativeBinding, json: string): Food {
  return decodeFood(JSON.parse(native(() => binding.normalizeFoodJson(json))));
}

export function convert(binding: NativeBinding, amount: number, from: Unit, to: Unit): number {
  return native(() => binding.convertUnit(amount, from.code, to.code));
}

export function calculate(binding: NativeBinding, nutrition: Nutrition, amount: number, unit: Unit): NutritionSet {
  const encoded = JSON.stringify(encodeNutrition(nutrition));
  return decodeNutritionSet(JSON.parse(native(() => binding.calculateNutrition(encoded, amount, unit.code))));
}
