import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { setImmediate } from "node:timers/promises";
import test from "node:test";
import { Worker } from "node:worker_threads";
import * as openfood from "openfood";
import {
  calculateNutrition, OpenFoodClient, SdkError, Unit, convertUnit, encodeFood, normalizeFoodJson,
  getNutrient, nutrientIds, per100g, per100ml, perServing, providerCapabilities, serving, standardNutrients,
} from "openfood";

const source = "pantry";
const food = (id) => ({
  identity: { providerId: source, externalId: id },
  name: `Oats ${id}`,
  provenance: { retrievedAt: "2026-01-01T00:00:00Z" },
});

test("installed API ranks results and retains the provider in a saved page", async () => {
  const events = [];
  const client = new OpenFoodClient({
    providers: [{
      id: source,
      capabilities: { textSearch: true, pagination: true },
      async search({ cursor }, { signal }) {
        assert.equal(signal.aborted, false);
        return {
          foods: [food(cursor ?? "1")],
          totalCount: (1n << 64n) - 1n,
          ...(cursor === undefined && { nextCursor: "2" }),
        };
      },
    }],
    ranker({ query, candidates }) {
      events.push(query);
      return candidates.map(() => (1n << 63n) - 1n);
    },
  });
  try {
    const results = await client.search("oats", { ranking: "custom", deduplicate: false });
    assert.equal(results.items[0].primary.name, "Oats 1");
    assert.equal(results.totalCount, (1n << 64n) - 1n);
    assert.equal(results.isPartial, false);
    const next = await results.nextPage();
    assert.equal(next.items[0].primary.name, "Oats 2");
    assert.equal(await next.nextPage(), null);
    assert.deepEqual(events, ["oats", "oats"]);
    assert.equal(convertUnit(2, Unit.kilogram, Unit.gram), 2000);
    await assert.rejects(client.search("", {}), (error) => error instanceof SdkError && error.code === "invalid_request");
  } finally {
    await client.close();
  }
  assert.equal(client.lifecycle, "closed");
});

test("aborting a removed provider reaches its attempt without leaking error text", { timeout: 10000 }, async () => {
  let admit;
  const entered = new Promise((resolve) => { admit = resolve; });
  let abort;
  const stopped = new Promise((resolve) => { abort = resolve; });
  const controller = new AbortController();
  controller.signal.addEventListener("abort", (event) => event.stopImmediatePropagation());
  const client = new OpenFoodClient({ providers: [{
    id: source,
    capabilities: { textSearch: true },
    async search(_request, { signal }) {
      signal.addEventListener("abort", abort, { once: true });
      admit();
      await stopped;
      throw new Error("private fixture value");
    },
  }] });
  try {
    const search = assert.rejects(client.search("oats", { signal: controller.signal }), (error) => {
      assert(error instanceof SdkError);
      assert.equal(error.code, "cancelled");
      assert(!error.message.includes("private fixture value"));
      return true;
    });
    await entered;
    client.removeProvider(source);
    controller.abort();
    await Promise.all([search, stopped]);
  } finally {
    controller.abort();
    await client.close();
  }
});

test("a dropped client and provider cycle is collectible", async () => {
  const reference = (() => {
    const provider = { id: source, capabilities: { textSearch: true }, search: () => ({ foods: [] }) };
    provider.client = new OpenFoodClient({ providers: [provider] });
    return new WeakRef(provider);
  })();
  for (let attempt = 0; attempt < 12; attempt++) {
    await setImmediate();
    globalThis.gc();
    if (reference.deref() === undefined) return;
  }
  assert.fail("the native registration retained a cycle through the provider");
});

test("a provider registered after a request starts is retained across removal", async () => {
  const { CoreClient } = await import(new URL("./node_modules/openfood/dist/client.js", import.meta.url));
  let result;
  let dispatch;
  let registered;
  const client = new CoreClient({ Client: class {
    registerHost(_id, _capabilities, callback) { registered = callback; }
    removeProvider() { registered = undefined; }
    search() {
      return new Promise((resolve) => { result = resolve; });
    }
  } });

  const searching = client.search("oats");
  client.registerProvider({ id: source, capabilities: { textSearch: true }, search: () => ({ foods: [food("1")] }) });
  dispatch = registered;
  client.removeProvider(source);
  await setImmediate();
  globalThis.gc();

  // Simulate Rust dispatching an admitted provider after releasing its registry entry.
  let stop;
  const cancellation = {
    cancelled: false,
    whenCancelled: () => new Promise((resolve) => { stop = resolve; }),
    cancel() { this.cancelled = true; stop(); },
  };
  const payload = JSON.stringify({
    call: { operation: "search", query: "oats", page_size: 1, cursor: null, filters: {} },
    options: { projection: { profile: "basic" } },
  });
  const response = JSON.parse(await dispatch(payload, cancellation));
  assert.equal(response.outcome.status, "success");
  assert.equal(response.outcome.reply.foods[0].name, "Oats 1");
  result({ resultJson: '{"items":[],"provider_results":[],"has_next_page":false}' });
  await searching;
});

test("partial results retain successful foods and typed failure details", async () => {
  const client = new OpenFoodClient({ providers: [
    {
      id: source,
      capabilities: { textSearch: true, idLookup: true },
      search: () => ({ foods: [food("1")] }),
      getById(id) {
        if (id === "failure") throw new SdkError("authentication");
        return id === "missing" ? null : food(id);
      },
    },
    { id: "locked", capabilities: { textSearch: true }, search() { throw new SdkError("authentication", { httpStatus: 401 }); } },
  ] });
  try {
    const result = await client.search("oats");
    assert.equal(result.items[0].primary.name, "Oats 1");
    assert.equal(result.isPartial, true);
    const error = result.providerResults.find(({ providerId }) => providerId === "locked").outcome.error;
    assert(error instanceof SdkError);
    assert.equal(error.code, "authentication");
    assert.equal(error.details.httpStatus, 401);
    const batch = await client.getBatch(["1", "failure", "missing", "1"], { provider: source });
    assert(batch.isPartial);
    assert.deepEqual(batch.items.map(({ outcome }) => outcome.status), ["found", "failed", "not_found", "found"]);
    assert.throws(
      () => client.registerProvider({ id: "malformed", capabilities: { textSearch: "no" } }),
      (error) => error instanceof SdkError && error.code === "invalid_request",
    );
  } finally {
    await client.close();
  }
});

test("client and registration policies set precedence, cache bounds and source limits", async () => {
  const languages = [];
  const provider = {
    id: source,
    capabilities: { idLookup: true, localization: { language: true }, restrictions: { allowCaching: true } },
    getById(id, { query }) {
      languages.push(query.language);
      return food(id);
    },
  };
  const client = new OpenFoodClient({ config: { defaults: { language: "en" }, cache: { maxEntries: 1 } } });
  try {
    client.registerProvider(provider, { enabled: false, priority: -2, defaults: { language: "tr" } });
    assert.equal(client.getProvider(source).enabled, false);
    assert.equal(client.getProvider(source).priority, -2);
    client.enableProvider(source);
    await client.getById("one", { provider: source });
    await client.getById("one", { provider: source });
    await client.getById("two", { provider: source, language: "fr" });
    await client.getById("one", { provider: source });
    client.clearCache();
    await client.getById("one", { provider: source });
    assert.deepEqual(languages, ["tr", "fr", "tr", "tr"]);
    client.removeProvider(source);
    client.registerProvider(provider, { maxCacheTtl: 0, quota: { maxAttempts: 1, window: 60_000 }, resilience: { timeout: 500 } });
    await client.getById("one", { provider: source });
    const limited = await client.getById("one", { provider: source });
    assert.equal(limited.providerResults[0].outcome.error.code, "rate_limit");
    assert.equal(languages.at(-1), "en");
    assert.equal(languages.length, 5);
  } finally {
    await client.close();
  }
  assert.throws(() => new OpenFoodClient({ config: { resilience: { timeout: -1 } } }), { code: "invalid_request" });
  assert.throws(() => new OpenFoodClient({ config: { resilience: { timeout: 0 } } }), { code: "invalid_request" });
});

test("diagnostics are local, editable per client and redacted", () => {
  const execution = spawnSync(process.execPath, ["--input-type=module", "--eval", `
    import { OpenFoodClient, SdkError } from 'openfood';
    async function query(id, logLevel) {
      const client = new OpenFoodClient({ config: { logLevel }, providers: [{
        id, capabilities: { idLookup: true }, getById() { throw new SdkError('authentication'); },
      }] });
      try { await client.getById('private-record-fixture', { provider: id }); }
      finally { await client.close(); }
    }
    await Promise.all([query('audible', 'debug'), query('quiet', 'none')]);
  `], { encoding: "utf8", timeout: 10_000 });
  assert.equal(execution.status, 0, execution.stderr);
  assert.match(execution.stderr, /food provider selected.*provider="audible"/);
  assert.match(execution.stderr, /provider="audible" code="authentication"/);
  assert.doesNotMatch(execution.stderr, /quiet|private-record-fixture/);
});

test("public exports, strict validation, fallback routing, rate-limit null clearing and lifecycle cleanup hold", async () => {
  // Public package exports expose canonical JSON encode/decode and nutrition helpers.
  assert.equal("decodeFood" in openfood, false);
  assert.equal(typeof encodeFood, "function");
  assert.equal("decodeSearchResult" in openfood, false);
  const roundTripped = normalizeFoodJson(JSON.stringify(encodeFood(food("export-check"))));
  assert.equal(roundTripped.identity.externalId, "export-check");
  const calculated = calculateNutrition(
    { sets: [{ basis: "standard_amount", amount: 100, unit: Unit.gram, nutrients: { protein: { value: 10, unit: Unit.gram } } }] },
    50,
    Unit.gram,
  );
  assert.equal(getNutrient(calculated, nutrientIds.protein).value, 5);
  assert.equal(typeof per100g, "function");
  assert.equal(typeof per100ml, "function");
  assert.equal(typeof perServing, "function");
  assert.equal(typeof serving, "function");
  assert.equal(typeof getNutrient, "function");
  assert.equal(typeof standardNutrients, "function");
  assert.equal(typeof providerCapabilities, "function");
  assert.equal(nutrientIds.protein, "protein");

  // Unknown config keys and conflicting defaults reject with invalid_request.
  assert.throws(() => new OpenFoodClient({ unknownKey: true }), { code: "invalid_request" });
  assert.throws(() => new OpenFoodClient({ config: { unknownConfig: true } }), { code: "invalid_request" });
  assert.throws(() => new OpenFoodClient({ config: { defaults: { language: "en" } }, defaultOptions: { language: "fr" } }), { code: "invalid_request" });

  // Partial-init rollback leaves client clean when a later provider registration fails.
  assert.throws(
    () => new OpenFoodClient({
      providers: [
        { id: "first", capabilities: { textSearch: true }, search: () => ({ foods: [] }) },
        { id: "first", capabilities: { textSearch: true }, search: () => ({ foods: [] }) },
      ],
    }),
    (error) => error instanceof SdkError && error.code === "invalid_request" && /duplicate provider/.test(error.message),
  );

  // Argument validation, fallback routing, rateLimit null override, and asyncDispose.
  const calls = [];
  const client = new OpenFoodClient({
    config: { resilience: { retry: { maxRetries: 0 }, rateLimit: { maxAttempts: 2, window: 60_000 } } },
    providers: [
      {
        id: "primary",
        capabilities: { idLookup: true, barcodeLookup: true },
        getById() {
          calls.push("primary");
          throw new SdkError("provider_unavailable");
        },
        getByBarcode() {
          calls.push("primary");
          throw new SdkError("provider_unavailable");
        },
      },
      {
        id: "backup",
        capabilities: { idLookup: true, barcodeLookup: true },
        getByBarcode(gtin) {
          calls.push("backup");
          return {
            foods: [{
              ...food("b1"),
              identity: { providerId: "backup", externalId: "b1", gtin },
            }],
          };
        },
      },
    ],
  });
  try {
    assert.throws(() => client.getProvider(123), { code: "invalid_request" });
    assert.throws(() => client.registerProvider(null), { code: "invalid_request" });
    assert.throws(() => client.registerProvider({ id: "bad", capabilities: { textSearch: true } }, { extraPolicy: 1 }), { code: "invalid_request" });
    await assert.rejects(client.search(123), { code: "invalid_request" });
    await assert.rejects(client.getBatch("not-array", { provider: "primary" }), { code: "invalid_request" });

    // FR-028 sequential fallback on provider_unavailable, plus maxAttempts: 0 and cross-realm AbortSignal.
    const lookup = await client.getByBarcode("00036000291452", {
      providers: ["primary"],
      fallback: { enabled: true, providers: ["backup"], triggers: ["provider_unavailable"] },
    });
    assert.equal(lookup.items[0].primary.identity.providerId, "backup");
    assert.deepEqual(calls, ["primary", "backup"]);

    const zeroAttemptFallback = await client.getByBarcode("00036000291452", {
      providers: ["primary"],
      fallback: { enabled: true, providers: ["backup"], triggers: ["provider_unavailable"], maxAttempts: 0 },
    });
    assert.equal(zeroAttemptFallback.items.length, 0);
    assert.equal(zeroAttemptFallback.providerResults[0].outcome.error.code, "provider_unavailable");
    assert.deepEqual(calls, ["primary", "backup", "primary"]);

    const foreignSignal = Object.assign(
      Object.create({ [Symbol.toStringTag]: "AbortSignal" }),
      { aborted: true, addEventListener() {}, removeEventListener() {} },
    );
    await assert.rejects(
      client.getById("oats-foreign", { provider: "primary", signal: foreignSignal }),
      { code: "cancelled" },
    );
    await assert.rejects(
      client.getById("oats-spoof", {
        provider: "primary",
        signal: { aborted: false, addEventListener() {}, removeEventListener() {} },
      }),
      { code: "invalid_request" },
    );

    // Third direct call to primary hits inherited client rateLimit (2 attempts / 60s).
    const limited = await client.getById("oats-2", { provider: "primary" });
    assert.equal(limited.providerResults[0].outcome.error.code, "rate_limit");

    // Replacing provider with rateLimit: null clears inherited client quota; omitted inherits it.
    client.removeProvider("primary");
    let directHits = 0;
    client.registerProvider({
      id: "primary",
      capabilities: { idLookup: true },
      getById(id) { directHits += 1; return food(id); },
    }, { resilience: { rateLimit: null } });
    await client.getById("a", { provider: "primary" });
    await client.getById("b", { provider: "primary" });
    assert.equal(directHits, 2);
  } finally {
    await client[Symbol.asyncDispose]();
  }
  assert.equal(client.lifecycle, "closed");
  assert.throws(() => client.enableProvider("backup"), { code: "client_closed" });

  // Terminal SearchPage releases its native/WASM handle immediately.
  const { CoreClient } = await import(new URL("./node_modules/openfood/dist/client.js", import.meta.url));
  let freedPages = 0;
  let freedClient = 0;
  const mockClient = new CoreClient({
    Cancellation: class { cancel() {} },
    Client: class {
      close() { return Promise.resolve(); }
      free() { freedClient += 1; }
      search() {
        return Promise.resolve({
          resultJson: JSON.stringify({ items: [], provider_results: [], has_next_page: false }),
          free() { freedPages += 1; },
        });
      }
    },
  });
  const terminalPage = await mockClient.search("oats");
  assert.equal(freedPages, 1);
  assert.equal(await terminalPage.nextPage(), null);
  await mockClient.close();
  assert.equal(freedClient, 1);
});

test("node worker_threads can run concurrent independent OpenFoodClient instances", async () => {
  const openfoodUrl = import.meta.resolve("openfood");
  const workerScript = `
    import { parentPort, workerData } from "node:worker_threads";
    const { OpenFoodClient } = await import(workerData.openfoodUrl);
    const client = new OpenFoodClient({
      providers: [{
        id: "worker_pantry",
        capabilities: { textSearch: true },
        async search({ query }) {
          return {
            foods: [{
              identity: { providerId: "worker_pantry", externalId: String(workerData.id) },
              name: query + "-" + workerData.id,
              provenance: { retrievedAt: "2026-01-01T00:00:00Z" },
            }],
          };
        },
      }],
    });
    const page = await client.search("oats");
    const name = page.items[0].primary.name;
    await client.close();
    parentPort.postMessage(name);
  `;
  const runWorker = (id) => new Promise((resolve, reject) => {
    const worker = new Worker(
      new URL(`data:text/javascript,${encodeURIComponent(workerScript)}`),
      { workerData: { id, openfoodUrl } },
    );
    worker.once("message", resolve);
    worker.once("error", reject);
    worker.once("exit", (code) => {
      if (code !== 0) reject(new Error(`Worker exited with status ${code}`));
    });
  });
  const results = await Promise.all([runWorker(1), runWorker(2)]);
  assert.deepEqual(results, ["oats-1", "oats-2"]);
});
