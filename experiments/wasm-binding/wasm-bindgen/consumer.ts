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
    const pending = first.search('custom', 'süt');
    await entered;
    check(first.remove('custom'));
    try {
      await first.search('custom', '');
      throw new Error('Expected RangeError');
    } catch (error) {
      check(error instanceof RangeError);
    }
    check(first.register('custom', async (query: string) => 'new:' + query));
    release();
    check(await pending === 'old:süt');
    const results = await Promise.all([first.search('custom', 'a'), second.search('custom', 'b')]);
    check(results.join(',') === 'new:a,isolated:b');
    check(first.register('error', async () => { throw new TypeError('foreign provider'); }));
    try {
      await first.search('error', '');
      throw new Error('Expected TypeError');
    } catch (error) {
      check(error instanceof TypeError && error.message === 'foreign provider');
    }
  } finally {
    first.free();
    second.free();
  }
  console.log('PASS direct browser wasm-bindgen TypeScript runtime');
}

main().catch(error => console.error('FAIL direct browser wasm-bindgen TypeScript runtime', error));
