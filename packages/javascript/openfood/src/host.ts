import {
  decodeFood, decodeQueryOptions, encodeBatchItem, encodeFood, encodeSdkError, SdkError,
  type BatchItem, type Food, type QueryOptions, type ProviderFeatures, type SearchFilters,
} from "./models.js";
import { array, i32, nonzeroU32, object, text, u64, type JsonValue } from "./models/wire.js";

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

function callbackError(error: unknown): JsonValue {
  try {
    if (error instanceof SdkError) return encodeSdkError(error);
  } catch {
    // The application may supply a subclass with throwing accessors.
  }
  return encodeSdkError(new SdkError("parse"));
}

async function runCallback<T>(token: NativeCancellation, work: (signal: AbortSignal) => MaybePromise<T>): Promise<T> {
  if (token.cancelled) {
    token.free?.();
    throw new SdkError("cancelled");
  }
  const controller = new AbortController();
  const watching = token.whenCancelled();
  const stopped = watching.then(() => {
    controller.abort();
    throw new SdkError("cancelled");
  });
  stopped.catch(() => {});
  try {
    const pending = Promise.resolve().then(() => {
      if (token.cancelled) throw new SdkError("cancelled");
      return work(controller.signal);
    });
    return await Promise.race([pending, stopped]);
  } finally {
    // This is the attempt's own child token. Resolve its watcher before freeing.
    token.cancel();
    await watching.catch(() => {});
    token.free?.();
  }
}

function barcodeReply(result: ProviderBarcodeResult): Readonly<Record<string, JsonValue>> {
  return {
    foods: result.foods.map(encodeFood),
    partial_error: result.partialError === undefined ? null : encodeSdkError(result.partialError),
  };
}

async function dispatch(provider: FoodProvider, data: unknown, signal: AbortSignal): Promise<JsonValue> {
  const envelope = object(data);
  const call = object(envelope.call);
  const { projection, ...settings } = object(envelope.options);
  const query = decodeQueryOptions({ ...object(projection), ...settings });
  const options = Object.freeze({ query, signal });

  switch (call.operation) {
    case "search": {
      if (provider.search === undefined) break;
      const { filters } = decodeQueryOptions({ filters: call.filters });
      const request: ProviderSearchRequest = Object.freeze({
        query: text.read(call.query),
        pageSize: nonzeroU32.read(call.page_size),
        ...(call.cursor === null ? {} : { cursor: text.read(call.cursor) }),
        filters: filters ?? {},
      });
      const result = await provider.search(request, options);
      return {
        ...barcodeReply(result),
        operation: "search",
        total_count: result.totalCount === undefined ? null : u64.write(result.totalCount),
        next_cursor: result.nextCursor ?? null,
      };
    }
    case "barcode": {
      if (provider.getByBarcode === undefined) break;
      const result = await provider.getByBarcode(text.read(call.gtin), options);
      return { ...barcodeReply(result), operation: "barcode" };
    }
    case "id": {
      if (provider.getById === undefined) break;
      const result = await provider.getById(text.read(call.external_id), options);
      return { operation: "id", food: result === null ? null : encodeFood(result) };
    }
    case "batch": {
      if (provider.getBatch === undefined) break;
      const items = await provider.getBatch(array(text).read(call.external_ids), options);
      return { operation: "batch", items: items.map(encodeBatchItem) };
    }
  }
  throw new SdkError("unsupported_operation");
}

export function hostProvider(provider: FoodProvider): HostCallback {
  // The registry and pending calls own the provider on the JavaScript side.
  // The native callback must not root a provider that refers back to its client.
  const reference = new WeakRef(provider);
  return async (request, token) => {
    try {
      const reply = await runCallback(token, (signal) => {
        const current = reference.deref();
        if (current === undefined) throw new SdkError("provider_unavailable");
        return dispatch(current, JSON.parse(request), signal);
      });
      return JSON.stringify({ version: 1, outcome: { status: "success", reply } });
    } catch (error) {
      return JSON.stringify({ version: 1, outcome: { status: "failure", error: callbackError(error) } });
    }
  };
}

export function hostRanker(ranker: FoodRanker): HostCallback {
  const reference = new WeakRef(ranker);
  return async (request, token) => {
    try {
      const scores = await runCallback(token, async (signal) => {
        const current = reference.deref();
        if (current === undefined) throw new SdkError("cancelled");
        const data = object(JSON.parse(request));
        if (!Array.isArray(data.candidates)) throw new SdkError("parse");
        const candidates: readonly RankingCandidate[] = Object.freeze(data.candidates.map((value) => {
          const entry = object(value);
          return Object.freeze({ food: decodeFood(entry.food), priority: i32.read(entry.priority) });
        }));
        const values = await current(Object.freeze({ query: text.read(data.query), candidates, signal }));
        const scores: string[] = [];
        for (const value of values) {
          if (scores.length === candidates.length || typeof value !== "bigint" ||
              value < -(1n << 63n) || value >= 1n << 63n) throw new SdkError("parse");
          scores.push(value.toString());
        }
        if (scores.length !== candidates.length) throw new SdkError("parse");
        return scores;
      });
      return JSON.stringify({ status: "success", scores });
    } catch (error) {
      return JSON.stringify({ status: "failure", error: callbackError(error) });
    }
  };
}
