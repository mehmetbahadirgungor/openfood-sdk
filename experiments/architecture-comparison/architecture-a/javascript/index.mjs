import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);
const native = require(process.env.OPENFOOD_A_NODE_LIB ?? fileURLToPath(new URL('./core.node', import.meta.url)));

export class Client {
  #native;
  #controllers = new Map();
  #cancelled = new Set();

  constructor({ baseUrl, timeoutMs = 1000, cacheTtlMs = 1000, cacheCapacity = 128 }) {
    this.#native = new native.Client(baseUrl, timeoutMs, cacheTtlMs, cacheCapacity);
  }

  register(providerId, provider) {
    const bridge = (error, kind, operationId, query) => {
      if (error) return Promise.resolve(JSON.stringify({ error: String(error) }));
      if (kind === 'cancel') {
        const controller = this.#controllers.get(operationId);
        if (controller) controller.abort();
        else this.#cancelled.add(operationId);
        return Promise.resolve(JSON.stringify({ cancelled: true }));
      }
      const controller = new AbortController();
      this.#controllers.set(operationId, controller);
      if (this.#cancelled.delete(operationId)) controller.abort();
      if (controller.signal.aborted) {
        this.#controllers.delete(operationId);
        return Promise.resolve(JSON.stringify({ error: 'provider operation was cancelled' }));
      }
      return Promise.resolve()
        .then(() => provider(query, { signal: controller.signal }))
        .then((foods) => JSON.stringify({ foods }), (error) => JSON.stringify({ error: error?.message ?? String(error) }))
        .finally(() => this.#controllers.delete(operationId));
    };
    return this.#native.register(providerId, bridge);
  }

  remove(providerId) {
    return this.#native.remove(providerId);
  }

  clearCache() {
    this.#native.clearCache();
  }

  async search(query, { providerIds, useCache = true, timeoutMs = 1000, signal } = {}) {
    const cancellation = new native.Cancellation();
    const cancel = () => cancellation.cancel();
    if (signal?.aborted) cancel();
    else signal?.addEventListener('abort', cancel, { once: true });
    try {
      const encoded = await this.#native.search(
        query,
        cancellation,
        providerIds,
        useCache,
        timeoutMs,
      );
      return JSON.parse(encoded);
    } finally {
      signal?.removeEventListener('abort', cancel);
    }
  }
}

export function normalizeGtin(value) {
  if (typeof value !== 'string' || !/^\d+$/.test(value) || ![8, 12, 13, 14].includes(value.length)) return null;
  const digits = [...value.slice(0, -1)].reverse();
  const total = digits.reduce((sum, digit, index) => sum + Number(digit) * (index % 2 === 0 ? 3 : 1), 0);
  if ((10 - (total % 10)) % 10 !== Number(value.at(-1))) return null;
  return value.padStart(14, '0');
}

export function processDocuments(offJson, usdaJson) {
  return JSON.parse(native.processDocuments(offJson, usdaJson));
}
