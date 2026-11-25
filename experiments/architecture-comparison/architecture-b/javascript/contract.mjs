import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { Client, normalizeGtin, processDocuments } from './sdk.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const fixture = async (name) => JSON.parse(await readFile(resolve(here, '../../fixtures', name), 'utf8'));
const baseUrl = process.env.BASE_URL;
assert.ok(baseUrl, 'BASE_URL is required');

const [expected, orchardFoods] = await Promise.all([
  fixture('expected-apple.json'),
  fixture('custom-apple.json'),
]);
assert.equal(normalizeGtin('036000291452'), '00036000291452');
assert.equal(normalizeGtin('036000291453'), null, 'invalid GTIN check digit was accepted');
const [offJson, usdaJson] = await Promise.all([
  readFile(resolve(here, '../../fixtures/off-apple.json'), 'utf8'),
  readFile(resolve(here, '../../fixtures/usda-apple.json'), 'utf8'),
]);
assert.deepEqual(
  processDocuments(offJson, usdaJson),
  (await fixture('expected-apple.json')).groups.filter((group) => group.gtin !== null),
);
const client = new Client({ baseUrl, timeoutMs: 3000, cacheTtlMs: 30000 });
assert.equal(client.register('orchard', async () => orchardFoods), true);
assert.equal(client.register('orchard', async () => orchardFoods), false);

const first = await client.search('apple');
assert.deepEqual(first.groups, expected.groups, 'normalized output differs from golden fixture');
assert.deepEqual(first.providers, expected.providers, 'provider status differs from golden fixture');
assert.equal(first.cacheHit, false);

const countsBefore = await (await fetch(`${baseUrl}/__stats`)).json();
const hit = await client.search(' apple ');
const countsAfter = await (await fetch(`${baseUrl}/__stats`)).json();
assert.equal(hit.cacheHit, true, 'equivalent query did not hit cache');
assert.deepEqual(countsBefore, countsAfter, 'cache hit issued HTTP requests');
client.clearCache();
assert.equal((await client.search('apple')).cacheHit, false, 'clearCache did not invalidate cache');

const other = new Client({ baseUrl, cacheTtlMs: 0 });
assert.equal(other.register('orchard', async () => orchardFoods), true, 'provider registry leaked across clients');
assert.equal(other.remove('orchard'), true);
assert.equal(other.remove('orchard'), false);

let releasePending;
let enterPending;
const pendingEntered = new Promise((resolve) => { enterPending = resolve; });
const pendingRelease = new Promise((resolve) => { releasePending = resolve; });
assert.equal(client.register('pending', async () => {
  enterPending();
  await pendingRelease;
  return [{ providerId: 'pending', externalId: 'old', gtin: null, name: 'Pending', brands: [], nutrients: {} }];
}), true);
const pending = client.search('inflight', { providerIds: ['pending'] });
await pendingEntered;
assert.equal(client.remove('pending'), true, 'in-flight provider removal failed');
const removed = await client.search('after-remove', { providerIds: ['pending'] });
assert.deepEqual(removed.groups, []);
assert.deepEqual(removed.providers, []);
releasePending();
assert.equal((await pending).groups[0].foods[0].name, 'Pending', 'removal cancelled an in-flight provider');

assert.equal(client.register('timed', async (_query, { signal }) => new Promise((resolve, reject) => {
  const timer = setTimeout(() => resolve([]), 200);
  signal.addEventListener('abort', () => { clearTimeout(timer); reject(signal.reason); }, { once: true });
})), true);
const timeout = await client.search('timeout-custom', { providerIds: ['timed'], timeoutMs: 20 });
assert.equal(timeout.providers[0].error.code, 'timeout', 'timeout was not a typed provider error');
const httpTimeout = await client.search('timeout', { providerIds: ['off'], timeoutMs: 20, useCache: false });
assert.equal(httpTimeout.providers[0].error.code, 'timeout', 'HTTP timeout was not a typed provider error');
client.remove('timed');

assert.equal(client.register('broken', async () => { throw new Error('custom provider exploded'); }), true);
const broken = await client.search('error-custom', { providerIds: ['broken'] });
assert.equal(broken.providers[0].error.code, 'provider', 'custom exception was not typed');
client.remove('broken');

let enterCancel;
let stopCancel;
const cancelEntered = new Promise((resolve) => { enterCancel = resolve; });
const cancelStopped = new Promise((resolve) => { stopCancel = resolve; });
assert.equal(client.register('cancel', async (_query, { signal }) => new Promise((_resolve, reject) => {
  enterCancel();
  signal.addEventListener('abort', () => { stopCancel(); reject(signal.reason); }, { once: true });
})), true);
const controller = new AbortController();
const cancelled = client.search('cancel', { providerIds: ['cancel'], timeoutMs: 3000, signal: controller.signal });
await cancelEntered;
controller.abort();
await assert.rejects(cancelled, { name: 'AbortError' });
await cancelStopped;

const partial = await client.search('unavailable', { providerIds: ['off', 'usda'], useCache: false });
const status = new Map(partial.providers.map((item) => [item.providerId, item]));
assert.equal(status.get('off').error.code, 'http');
assert.equal(status.get('usda').status, 'success');
const malformed = await client.search('malformed', { providerIds: ['off'], useCache: false });
assert.equal(malformed.providers[0].error.code, 'parse');

const concurrent = await Promise.all(Array.from({ length: 8 }, (_, index) =>
  client.search(`parallel-${index}`, { providerIds: ['off', 'usda'], useCache: false })));
assert.ok(concurrent.every((item) => item.groups.length === 1 && item.groups[0].foods.length === 2), JSON.stringify(concurrent));

console.log('PASS Architecture B JavaScript contract');
