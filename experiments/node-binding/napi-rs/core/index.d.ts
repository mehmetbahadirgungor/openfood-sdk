export type Provider = (query: string, signal: AbortSignal) => Promise<string>;
export class ProviderError extends Error {}
export class SearchTimeout extends Error {}

export class Client {
  register(id: string, provider: Provider): boolean;
  remove(id: string): boolean;
  search(id: string, query: string, timeoutMs: number, signal?: AbortSignal): Promise<string>;
}
