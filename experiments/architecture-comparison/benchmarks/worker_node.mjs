#!/usr/bin/env node
import { readFile } from 'node:fs/promises';
import { performance } from 'node:perf_hooks';
import { isDeepStrictEqual } from 'node:util';
import { pathToFileURL } from 'node:url';

const WARMUPS = 5;
const BATCHES = 30;
const PROCESS_OPS = 50;
const SEQUENTIAL_OPS = 20;
const architecture = process.env.ARCH;
const fixtures = process.env.FIXTURES_DIR;

function quantile(values, fraction) {
  const ordered = [...values].sort((a, b) => a - b);
  if (ordered.length === 1) return ordered[0];
  const position = (ordered.length - 1) * fraction;
  const lower = Math.floor(position);
  const upper = Math.min(lower + 1, ordered.length - 1);
  return ordered[lower] * (1 - (position - lower)) + ordered[upper] * (position - lower);
}

function cpuMicros() {
  const value = process.cpuUsage();
  return value.user + value.system;
}

const offJson = await readFile(`${fixtures}/off-apple.json`, 'utf8');
const usdaJson = await readFile(`${fixtures}/usda-apple.json`, 'utf8');
const expected = JSON.parse(await readFile(`${fixtures}/expected-apple.json`, 'utf8'))
  .groups.filter((group) => group.gtin !== null);
const entry = architecture === 'a'
  ? process.env.ARCH_A_NODE_ENTRY
  : process.env.ARCH_B_NODE_ENTRY;
const importStart = performance.now();
const sdk = await import(pathToFileURL(entry).href);
const importNs = Math.round((performance.now() - importStart) * 1e6);
const clientStart = performance.now();
const client = new sdk.Client({ baseUrl: process.env.BASE_URL, timeoutMs: 3000, cacheTtlMs: 0 });
const clientInitNs = Math.round((performance.now() - clientStart) * 1e6);
const initialized = {
  import_ns: importNs,
  client_init_ns: clientInitNs,
  total_init_ns: importNs + clientInitNs,
  idle_rss_bytes: process.memoryUsage.rss(),
};
console.log(JSON.stringify({ type: 'ready', ...initialized }));
process.stdin.setEncoding('utf8');
await new Promise((resolve) => process.stdin.once('data', resolve));

const samples = { process_ns: [], end_to_end_ns: [], concurrency: {} };
const cpu = {};
function processDocuments() {
  const groups = sdk.processDocuments(offJson, usdaJson);
  if (!isDeepStrictEqual(groups, expected)) {
    throw new Error('processing-only output differs from golden fixture');
  }
}

for (let index = 0; index < WARMUPS; index++) processDocuments();
let before = cpuMicros();
for (let batch = 0; batch < BATCHES; batch++) {
  const batchStart = performance.now();
  for (let index = 0; index < PROCESS_OPS; index++) {
    const start = performance.now();
    processDocuments();
    samples.process_ns.push(Math.round((performance.now() - start) * 1e6));
  }
  samples.process_batch_ns ??= [];
  samples.process_batch_ns.push(Math.round((performance.now() - batchStart) * 1e6));
}
cpu.processing_ns = (cpuMicros() - before) * 1000;

async function search(query) {
  const result = await client.search(query, {
    providerIds: ['off', 'usda'],
    useCache: false,
    timeoutMs: 3000,
  });
  if (!isDeepStrictEqual(result.groups, expected)) {
    throw new Error('HTTP search output differs from golden fixture');
  }
  return result;
}

for (let index = 0; index < WARMUPS; index++) await search(`bench-${architecture}-warm-${index}`);
before = cpuMicros();
for (let batch = 0; batch < BATCHES; batch++) {
  const batchStart = performance.now();
  for (let index = 0; index < SEQUENTIAL_OPS; index++) {
    const start = performance.now();
    await search(`bench-${architecture}-seq-${index}`);
    samples.end_to_end_ns.push(Math.round((performance.now() - start) * 1e6));
  }
  samples.end_to_end_batch_ns ??= [];
  samples.end_to_end_batch_ns.push(Math.round((performance.now() - batchStart) * 1e6));
}
cpu.end_to_end_ns = (cpuMicros() - before) * 1000;

for (const concurrency of [8, 32]) {
  const operationsPerBatch = concurrency;
  const batches = [];
  for (let warmup = 0; warmup < WARMUPS; warmup++) {
    await Promise.all(Array.from({ length: operationsPerBatch }, (_, index) =>
      search(`bench-${architecture}-c${concurrency}-${index}`)));
  }
  before = cpuMicros();
  for (let batch = 0; batch < BATCHES; batch++) {
    const queries = Array.from({ length: operationsPerBatch }, (_, index) =>
      `bench-${architecture}-c${concurrency}-${index}`);
    const start = performance.now();
    await Promise.all(queries.map(search));
    batches.push({ wall_ns: Math.round((performance.now() - start) * 1e6), operations: operationsPerBatch });
  }
  cpu[`c${concurrency}_ns`] = (cpuMicros() - before) * 1000;
  samples.concurrency[String(concurrency)] = batches;
}

console.log(JSON.stringify({
  type: 'result',
  architecture,
  language: 'javascript',
  initialized,
  samples,
  cpu_ns: cpu,
  sample_counts: {
    process_operations: samples.process_ns.length,
    end_to_end_operations: samples.end_to_end_ns.length,
    concurrent_batches_per_level: BATCHES,
    warmup_batches: WARMUPS,
  },
  latency_summary_ns: {
    process_median: quantile(samples.process_ns, 0.5),
    process_p95: quantile(samples.process_ns, 0.95),
    process_p99: quantile(samples.process_ns, 0.99),
    end_to_end_median: quantile(samples.end_to_end_ns, 0.5),
    end_to_end_p95: quantile(samples.end_to_end_ns, 0.95),
    end_to_end_p99: quantile(samples.end_to_end_ns, 0.99),
  },
}));
