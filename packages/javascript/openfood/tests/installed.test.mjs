import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { setImmediate } from "node:timers/promises";
import test from "node:test";
import { OpenFoodClient, SdkError, Unit, convertUnit } from "openfood";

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
