import initialize, { Client } from './pkg/openfood_poc_browser.js';

function check(condition: boolean): asserts condition {
  if (!condition) throw new Error('Browser binding assertion failed');
}

async function main() {
  await initialize();
  const first = new Client();
  const second = new Client();
  try {
    let enter!: () => void, release!: () => void;
    const entered = new Promise<void>(resolve => { enter = resolve; });
    const released = new Promise<void>(resolve => { release = resolve; });
    check(first.register('custom', async (query: string) => {
      enter();
      await released;
      return 'old:' + query;
    }));
    check(second.register('custom', async (query: string) => 'isolated:' + query));
    const pending = first.search('custom', 'süt', undefined);
    await entered;
    check(first.remove('custom'));
    try {
      await first.search('custom', '', undefined);
      throw new Error('Expected RangeError');
    } catch (error) {
      check(error instanceof RangeError);
    }
    check(first.register('custom', async (query: string) => 'new:' + query));
    release();
    check(await pending === 'old:süt');
    const results = await Promise.all([first.search('custom', 'a', undefined), second.search('custom', 'b', undefined)]);
    check(results.join(',') === 'new:a,isolated:b');
    check(first.register('error', async () => { throw new TypeError('foreign provider'); }));
    try {
      await first.search('error', '', undefined);
      throw new Error('Expected TypeError');
    } catch (error) {
      check(error instanceof TypeError && error.message === 'foreign provider');
    }
    check(first.register('fetch', async (_: string, signal: AbortSignal) => {
      const response = await fetch('./fixture.txt', { signal });
      check(response.ok);
      return response.text();
    }));
    check(await first.search('fetch', '', new AbortController().signal) === 'apple fixture\n');

    check(first.register('slow', async (_: string, signal: AbortSignal) => {
      signal.throwIfAborted();
      return new Promise<string>((_, reject) => {
        signal.addEventListener('abort', () => reject(signal.reason), { once: true });
      });
    }));
    const controller = new AbortController();
    const pendingAbort = first.search('slow', '', controller.signal);
    controller.abort();
    try {
      await pendingAbort;
      throw new Error('Expected AbortError');
    } catch (error) {
      check(error instanceof DOMException && error.name === 'AbortError');
    }
    try {
      await first.search('slow', '', AbortSignal.timeout(50));
      throw new Error('Expected TimeoutError');
    } catch (error) {
      check(error instanceof DOMException && error.name === 'TimeoutError');
    }

  } finally {
    first.free();
    second.free();
  }
  console.log('PASS direct browser wasm-bindgen TypeScript runtime');
}

main().catch(error => console.error('FAIL direct browser wasm-bindgen TypeScript runtime', error));
