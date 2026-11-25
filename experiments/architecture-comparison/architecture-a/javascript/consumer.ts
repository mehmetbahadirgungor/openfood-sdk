import {
  Client,
  normalizeGtin,
  type AsyncProvider,
  type SearchResult,
} from 'openfood-architecture-comparison-a';

const orchard: AsyncProvider = async (_query, { signal }) => {
  if (signal.aborted) throw signal.reason;
  return [{
    providerId: 'orchard',
    externalId: 'custom-1',
    gtin: null,
    name: 'Custom food',
    brands: [],
    retrievedAt: '2026-01-01T00:00:00Z',
    nutrients: {},
  }];
};

const client = new Client({ baseUrl: 'http://127.0.0.1:18476' });
client.register('orchard', orchard);
const result: Promise<SearchResult> = client.search('apple', {
  signal: AbortSignal.timeout(500),
});
const gtin: string | null = normalizeGtin('036000291452');
void [result, gtin];
