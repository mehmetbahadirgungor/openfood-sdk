export type Provider<T> = {
  search(query: string): T | Promise<T>;
};

export function search(libraryPath: string, query: string): string;
export function callProvider<T>(
  callback: (query: string) => T | Promise<T>,
  query: string,
): T | Promise<T>;
