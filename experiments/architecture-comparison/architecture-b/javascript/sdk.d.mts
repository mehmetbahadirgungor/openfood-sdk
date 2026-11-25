export type Nutrient = { value: number; unit: string; basis: 'per_100g' };
export type Food = {
  providerId: string;
  externalId: string;
  gtin: string | null;
  name: string;
  brands: string[];
  retrievedAt: string;
  nutrients: Record<string, Nutrient>;
};
export type ProviderContext = { signal: AbortSignal };
export type AsyncProvider = (query: string, context: ProviderContext) => Promise<Food[]>;
export type SearchResult = {
  groups: Array<{ key: string; gtin: string | null; foods: Food[] }>;
  providers: Array<{ providerId: string; status: 'success' | 'error'; error: null | { code: string; message: string } }>;
  cacheHit: boolean;
};
export class ProviderFailure extends Error { code: string; }
export class Client {
  constructor(options: { baseUrl: string; timeoutMs?: number; cacheTtlMs?: number; cacheCapacity?: number });
  register(providerId: string, callback: AsyncProvider): boolean;
  remove(providerId: string): boolean;
  clearCache(): void;
  search(query: string, options?: { providerIds?: string[]; useCache?: boolean; timeoutMs?: number; signal?: AbortSignal }): Promise<SearchResult>;
}
export function normalizeGtin(value: string): string | null;
export function parseOff(document: unknown): Food[];
export function parseUsda(document: unknown): Food[];
export function aggregate(foods: Food[]): SearchResult['groups'];
