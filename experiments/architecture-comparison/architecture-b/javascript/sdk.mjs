/** Independent Node.js implementation used only for the comparison. */

import { performance } from 'node:perf_hooks';

const RETRIEVED_AT = '2026-01-01T00:00:00Z';

export class ProviderFailure extends Error {
  constructor(code, message) {
    super(message);
    this.code = code;
  }
}

export function normalizeGtin(value) {
  if (typeof value !== 'string' || !/^\d+$/.test(value) || ![8, 12, 13, 14].includes(value.length)) return null;
  const digits = [...value.slice(0, -1)].reverse();
  const total = digits.reduce((sum, digit, index) => sum + Number(digit) * (index % 2 === 0 ? 3 : 1), 0);
  if ((10 - (total % 10)) % 10 !== Number(value.at(-1))) return null;
  return value.padStart(14, '0');
}

function nutrient(value, unit, basis = 'per_100g') {
  return { value, unit, basis };
}

function isNumber(value) {
  return typeof value === 'number' && Number.isFinite(value);
}

export function parseOff(document) {
  return (document.products ?? []).map((product) => {
    const nutrients = {};
    const aliases = {
      'energy-kcal_100g': ['energy', 'kcal'],
      proteins_100g: ['protein', 'g'],
      carbohydrates_100g: ['carbohydrate', 'g'],
      sugars_100g: ['sugars', 'g'],
      fat_100g: ['fat', 'g'],
    };
    for (const [sourceKey, [key, unit]] of Object.entries(aliases)) {
      const value = product.nutriments?.[sourceKey];
      if (isNumber(value)) nutrients[key] = nutrient(value, unit);
    }
    return {
      providerId: 'off',
      externalId: String(product.code),
      gtin: normalizeGtin(String(product.code)),
      name: product.product_name ?? '',
      brands: (product.brands ?? '').split(',').map((item) => item.trim()).filter(Boolean),
      retrievedAt: RETRIEVED_AT,
      nutrients,
    };
  });
}

export function parseUsda(document) {
  const aliases = new Map([
    [1008, ['energy', 'kcal', new Set(['kcal'])]],
    [1003, ['protein', 'g', new Set(['g'])]],
    [1005, ['carbohydrate', 'g', new Set(['g'])]],
    [2000, ['sugars', 'g', new Set(['g'])]],
    [1004, ['fat', 'g', new Set(['g'])]],
  ]);
  return (document.foods ?? []).map((record) => {
    const nutrients = {};
    for (const item of record.foodNutrients ?? []) {
      const mapping = aliases.get(item.nutrientId);
      if (mapping && mapping[2].has(item.unitName) && isNumber(item.value)) {
        nutrients[mapping[0]] = nutrient(item.value, mapping[1]);
      }
    }
    return {
      providerId: 'usda',
      externalId: String(record.fdcId),
      gtin: record.gtinUpc ? normalizeGtin(String(record.gtinUpc)) : null,
      name: record.description ?? '',
      brands: [],
      retrievedAt: RETRIEVED_AT,
      nutrients,
    };
  });
}

function parseCustom(foods, providerId) {
  if (!Array.isArray(foods)) throw new ProviderFailure('parse', 'custom provider must return a food array');
  return foods.map((item) => {
    if (item.providerId !== providerId) throw new ProviderFailure('provider', 'custom provider returned a mismatched provider id');
    return {
      providerId,
      externalId: String(item.externalId),
      gtin: item.gtin ? normalizeGtin(item.gtin) : null,
      name: item.name,
      brands: [...(item.brands ?? [])],
      retrievedAt: RETRIEVED_AT,
      nutrients: structuredClone(item.nutrients ?? {}),
    };
  });
}

export function aggregate(foods) {
  const groups = new Map();
  for (const food of foods) {
    const key = food.gtin ? `gtin:${food.gtin}` : `source:${food.providerId}:${food.externalId}`;
    if (!groups.has(key)) groups.set(key, { key, gtin: food.gtin, foods: [] });
    groups.get(key).foods.push(food);
  }
  for (const group of groups.values()) {
    group.foods.sort((a, b) => `${a.providerId}\0${a.externalId}`.localeCompare(`${b.providerId}\0${b.externalId}`));
  }
  return [...groups.keys()].sort().map((key) => groups.get(key));
}

export function processDocuments(offJson, usdaJson) {
  return aggregate([...parseOff(JSON.parse(offJson)), ...parseUsda(JSON.parse(usdaJson))]);
}

function status(providerId, state, error = null) {
  return { providerId, status: state, error };
}

export class Client {
  #providers = new Map();
  #cache = new Map();

  constructor({ baseUrl, timeoutMs = 1000, cacheTtlMs = 1000, cacheCapacity = 128 }) {
    this.baseUrl = baseUrl.replace(/\/$/, '');
    this.timeoutMs = timeoutMs;
    this.cacheTtlMs = cacheTtlMs;
    this.cacheCapacity = cacheCapacity;
    this.#providers.set('off', { kind: 'off' });
    this.#providers.set('usda', { kind: 'usda' });
  }

  register(providerId, callback) {
    if (!providerId || this.#providers.has(providerId)) return false;
    this.#providers.set(providerId, { callback });
    return true;
  }

  remove(providerId) {
    return this.#providers.delete(providerId);
  }

  clearCache() {
    this.#cache.clear();
  }

  async #fetch(providerId, query, timeoutMs, signal) {
    const deadline = AbortSignal.timeout(timeoutMs);
    const combined = signal ? AbortSignal.any([signal, deadline]) : deadline;
    let response;
    try {
      response = await fetch(`${this.baseUrl}/${providerId}?query=${encodeURIComponent(query)}`, { signal: combined });
    } catch (error) {
      if (signal?.aborted) throw signal.reason ?? new DOMException('Aborted', 'AbortError');
      if (deadline.aborted) throw new ProviderFailure('timeout', 'provider exceeded request deadline');
      throw new ProviderFailure('http', error.name);
    }
    if (!response.ok) throw new ProviderFailure('http', `HTTP ${response.status}`);
    try {
      return await response.json();
    } catch {
      throw new ProviderFailure('parse', 'invalid JSON response');
    }
  }

  async #runProvider(providerId, provider, query, timeoutMs, signal) {
    try {
      let foods;
      if (provider.kind) {
        const document = await this.#fetch(providerId, query, timeoutMs, signal);
        foods = provider.kind === 'off' ? parseOff(document) : parseUsda(document);
      } else {
        const deadline = AbortSignal.timeout(timeoutMs);
        const combined = signal ? AbortSignal.any([signal, deadline]) : deadline;
        let value;
        try {
          value = await provider.callback(query, { signal: combined });
        } catch (error) {
          if (signal?.aborted) throw signal.reason ?? new DOMException('Aborted', 'AbortError');
          if (deadline.aborted) throw new ProviderFailure('timeout', 'provider exceeded request deadline');
          throw error;
        }
        if (deadline.aborted) throw new ProviderFailure('timeout', 'provider exceeded request deadline');
        foods = parseCustom(value, providerId);
      }
      return { foods, status: status(providerId, 'success') };
    } catch (error) {
      if (signal?.aborted) throw signal.reason ?? new DOMException('Aborted', 'AbortError');
      if (error instanceof ProviderFailure) {
        return { foods: [], status: status(providerId, 'error', { code: error.code, message: error.message }) };
      }
      return { foods: [], status: status(providerId, 'error', { code: 'provider', message: error.message ?? String(error) }) };
    }
  }

  async search(query, { providerIds, useCache = true, timeoutMs = this.timeoutMs, signal } = {}) {
    const ids = [...(providerIds ?? this.#providers.keys())].filter((id) => this.#providers.has(id)).sort();
    const snapshot = ids.map((id) => [id, this.#providers.get(id)]);
    const key = `${query.trim().toLocaleLowerCase()}\0${ids.join(',')}`;
    const now = performance.now();
    const cached = this.#cache.get(key);
    if (useCache && cached && cached.expiry > now) {
      this.#cache.delete(key);
      this.#cache.set(key, cached);
      return structuredClone({ ...cached.value, cacheHit: true });
    }
    const outcomes = await Promise.all(snapshot.map(([id, provider]) => this.#runProvider(id, provider, query, timeoutMs, signal)));
    if (signal?.aborted) throw signal.reason ?? new DOMException('Aborted', 'AbortError');
    const foods = outcomes.flatMap((outcome) => outcome.foods);
    const providers = outcomes.map((outcome) => outcome.status).sort((a, b) => a.providerId.localeCompare(b.providerId));
    const result = { groups: aggregate(foods), providers, cacheHit: false };
    if (useCache && this.cacheCapacity > 0 && this.cacheTtlMs > 0 && providers.every((item) => item.status === 'success')) {
      this.#cache.set(key, { expiry: now + this.cacheTtlMs, value: structuredClone(result) });
      while (this.#cache.size > this.cacheCapacity) this.#cache.delete(this.#cache.keys().next().value);
    }
    return result;
  }
}
