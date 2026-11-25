import initialize, { Client as WasmClient } from './openfood_poc_browser.js';

export default initialize;

export type Provider = (query: string, signal: AbortSignal) => Promise<string>;
export interface SearchOptions {
  signal?: AbortSignal;
}

export class Client {
  readonly #client = new WasmClient();
  readonly #defaultSignal = new AbortController().signal;

  register(id: string, provider: Provider): boolean {
    return this.#client.register(id, provider);
  }

  remove(id: string): boolean {
    return this.#client.remove(id);
  }

  search(id: string, query: string, options: SearchOptions = {}): Promise<string> {
    return this.#client.search(id, query, options.signal ?? this.#defaultSignal);
  }

  dispose(): void {
    this.#client.free();
  }
}
