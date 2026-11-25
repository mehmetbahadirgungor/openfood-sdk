const assert = require('node:assert/strict');
const { Worker, isMainThread } = require('node:worker_threads');
const { spawnSync } = require('node:child_process');
const { Client, ProviderError, SearchTimeout } = require('openfood-poc-napi');
const off = require('openfood-poc-napi-off');
const usda = require('openfood-poc-napi-usda');

function registerTracked(client) {
  const state = { prefix: 'tracked' };
  assert(client.register('tracked', async query => state.prefix + query));
  return new WeakRef(state);
}

async function checkReleased(reference) {
  for (let attempt = 0; attempt < 50; attempt++) {
    await new Promise(resolve => setImmediate(resolve));
    global.gc();
    if (reference.deref() === undefined) return;
  }
  assert.fail('Removed provider still retains its callback state');
}

async function main() {
  for (const command of ['rustc', 'cargo']) {
    assert.equal(spawnSync(command, ['--version']).error?.code, 'ENOENT');
  }
  const first = new Client();
  const second = new Client();
  assert(off(first));
  assert(usda(first));
  assert(off(second));
  assert(!off(first));
  assert.equal(await first.search('off', 'süt', 5000), 'off:süt');
  assert.equal(await first.search('usda', '', 5000), 'usda:');
  let enter, release;
  const entered = new Promise(resolve => { enter = resolve; });
  const released = new Promise(resolve => { release = resolve; });
  assert(first.register('pending', async query => {
    enter();
    await released;
    return 'old:' + query;
  }));
  const pending = first.search('pending', 'rice', 5000);
  await entered;
  assert(first.remove('pending'));
  assert(first.remove('off'));
  await assert.rejects(first.search('off', '', 5000), /unknown provider/);
  assert.equal(await second.search('off', '', 5000), 'off:');
  assert(first.register('pending', async query => 'new:' + query));
  const inputs = Array.from({ length: 20 }, (_, i) => String(i));
  assert.deepEqual(
    await Promise.all(inputs.map(query => first.search('pending', query, 5000))),
    inputs.map(query => 'new:' + query),
  );
  release();
  assert.equal(await pending, 'old:rice');
  assert(first.register('broken', async () => { throw new Error('provider failed'); }));
  await assert.rejects(first.search('broken', '', 5000), { name: 'Error', message: 'provider failed' });
  await assert.rejects(first.search('broken', '', 5000), ProviderError);
  let start, stop;
  let started, stopped;
  const reset = () => {
    started = new Promise(resolve => { start = resolve; });
    stopped = new Promise(resolve => { stop = resolve; });
  };
  reset();
  assert(first.register('slow', async (_, signal) => {
    start();
    return new Promise(resolve => signal.addEventListener('abort', () => {
      stop();
      resolve('cancelled');
    }, { once: true }));
  }));
  await assert.rejects(first.search('slow', '', 1000), SearchTimeout);
  await stopped;
  reset();
  const abort = new AbortController();
  const cancelled = first.search('slow', '', 5000, abort.signal);
  await started;
  abort.abort();
  await assert.rejects(cancelled, DOMException);
  await stopped;
  const weak = registerTracked(first);
  assert(first.remove('tracked'));
  await checkReleased(weak);
  console.log('PASS NAPI-RS npm packages: callback promises, isolation, replacement, concurrency, cancellation and timeout');
}

async function run() {
  if (!isMainThread) return main();
  await Promise.all([
    main(),
    ...Array.from({ length: 3 }, () => new Promise((resolve, reject) => {
      const worker = new Worker(__filename);
      worker.once('error', reject);
      worker.once('exit', code => code === 0 ? resolve() : reject(new Error(`Worker exited: ${code}`)));
    })),
  ]);
  console.log('PASS NAPI-RS on the main thread and three concurrent Node workers');
}

const watchdog = setTimeout(() => { throw new Error('NAPI-RS consumer timed out'); }, 15000);
run().catch(error => {
  console.error(error);
  process.exitCode = 1;
}).finally(() => clearTimeout(watchdog));
