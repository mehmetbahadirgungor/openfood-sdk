import initialize, { Client } from 'openfood-poc-browser';
import { register as registerOff } from 'openfood-poc-browser-off';
import { register as registerUsda } from 'openfood-poc-browser-usda';

function check(condition: boolean): asserts condition {
  if (!condition) throw new Error('Browser binding assertion failed');
}

function registerTracked(client: Client, id: string): WeakRef<Function> {
  const callback = async (query: string) => id + query;
  check(client.register(id, callback));
  return new WeakRef(callback);
}

async function checkReleased(reference: WeakRef<Function>) {
  const forceGc = (globalThis as typeof globalThis & { gc?: () => void }).gc;
  check(typeof forceGc === 'function');
  for (let i = 0; i < 50; i++) {
    await new Promise(resolve => setTimeout(resolve, 0));
    forceGc();
    if (reference.deref() === undefined) return;
  }
  throw new Error('Removed provider callback is still retained');
}

async function main() {
  await initialize();
  const first = new Client();
  const second = new Client();
  try {
    check(registerOff(first));
    check(registerUsda(first));
    check(registerOff(second));
    check(await first.search('off', 'apple', undefined) === 'off:apple');
    check(await first.search('usda', 'apple', undefined) === 'usda:apple');
    check(first.remove('off'));
    check(await second.search('off', 'apple', undefined) === 'off:apple');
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

    const fixtureOrigin = new URL(location.href).searchParams.get('fixtureOrigin');
    check(fixtureOrigin !== null);
    check(first.register('cors', async (path: string, signal: AbortSignal) => {
      const response = await fetch(new URL(path, fixtureOrigin), { signal });
      return response.text();
    }));
    check(await first.search('cors', '/allowed', undefined) === 'cross-origin apple');
    try {
      await first.search('cors', '/blocked', undefined);
      throw new Error('Expected browser CORS rejection');
    } catch (error) {
      check(error instanceof TypeError);
    }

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

    if ('gc' in globalThis) {
      const removed = registerTracked(first, 'removed');
      check(first.remove('removed'));
      await checkReleased(removed);

      const disposable = new Client();
      const disposed = registerTracked(disposable, 'disposed');
      disposable.free();
      await checkReleased(disposed);
      console.log('PASS WASM callback state became collectible');
    }
  } finally {
    first.free();
    second.free();
  }
  console.log('PASS direct browser wasm-bindgen TypeScript runtime');
}

main().catch(error => console.error('FAIL direct browser wasm-bindgen TypeScript runtime', error));
