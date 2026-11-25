import { Client, type AsyncProvider, type SearchResult } from './sdk.mjs';

const custom: AsyncProvider = async (_query, { signal }) => {
  if (signal.aborted) throw signal.reason;
  return [{
    providerId: 'example',
    externalId: 'custom-1',
    gtin: null,
    name: 'Custom food',
    brands: [],
    retrievedAt: '2026-01-01T00:00:00Z',
    nutrients: {},
  }];
};

const client = new Client({ baseUrl: 'http://127.0.0.1:18476' });
client.register('example', custom);
const result: Promise<SearchResult> = client.search('apple', { signal: AbortSignal.timeout(500) });
void result;
