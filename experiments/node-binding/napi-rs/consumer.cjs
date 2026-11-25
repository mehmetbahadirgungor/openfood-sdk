const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const { Client, ProviderError, SearchTimeout } = require('openfood-poc-napi');
const off = require('openfood-poc-napi-off');
const usda = require('openfood-poc-napi-usda');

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
  await assert.rejects(first.search('slow', '', 100), SearchTimeout);
  await stopped;
  reset();
  const abort = new AbortController();
  const cancelled = first.search('slow', '', 5000, abort.signal);
  await started;
  abort.abort();
  await assert.rejects(cancelled, DOMException);
  await stopped;
  console.log('PASS NAPI-RS npm packages: callback promises, isolation, replacement, concurrency, cancellation and timeout');
}

const watchdog = setTimeout(() => { throw new Error('NAPI-RS consumer timed out'); }, 15000);
main().catch(error => {
  console.error(error);
  process.exitCode = 1;
}).finally(() => clearTimeout(watchdog));
