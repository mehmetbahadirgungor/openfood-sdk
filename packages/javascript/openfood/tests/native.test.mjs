import assert from "node:assert/strict";
import { once } from "node:events";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { createServer } from "node:net";
import test from "node:test";

const require = createRequire(import.meta.url);
const addon = require(process.env.OPENFOOD_NODE_ADDON);
const endpoint = "https://127.0.0.1:9";
const capabilities = JSON.stringify({
  text_search: true,
  pagination: true,
  barcode_lookup: true,
  id_lookup: true,
  batch_lookup: true,
  upstream_field_selection: false,
  filters: { brand: false, category: false, country: false },
  localization: { language: false, country: false },
  restrictions: { allow_caching: false, allow_raw_data: false, allow_extensions: false },
});

function fixtureFood(provider, id) {
  return {
    identity: { provider_id: provider, external_id: id, gtin: "036000291452" },
    name: `Oats ${id}`,
    description: "Full profile only",
    provenance: { retrieved_at: "2026-01-01T00:00:00Z" },
  };
}

function reply(operation, payload) {
  return JSON.stringify({ version: 1, outcome: { status: "success", reply: { operation, ...payload } } });
}

function hostProvider(provider) {
  return async (request, cancellation) => {
    assert.equal(cancellation.cancelled, false);
    const { call } = JSON.parse(request);
    switch (call.operation) {
      case "search":
        return reply("search", {
          foods: [fixtureFood(provider, call.cursor ?? "1")],
          total_count: "18446744073709551615",
          next_cursor: call.cursor === null ? "2" : null,
        });
      case "barcode":
        return reply("barcode", { foods: [fixtureFood(provider, "1")] });
      case "id":
        return reply("id", { food: fixtureFood(provider, call.external_id) });
      case "batch":
        return reply("batch", {
          items: call.external_ids.map((id) => ({
            external_id: id,
            outcome: id === "missing"
              ? { status: "not_found" }
              : { status: "found", food: fixtureFood(provider, id) },
          })),
        });
      default:
        throw new Error("unexpected provider operation");
    }
  };
}

function isSdkError(code, reason) {
  return (error) => {
    const payload = JSON.parse(error.message);
    assert.equal(payload.code, code);
    if (reason) assert.equal(payload.details.invalid_request, reason);
    return true;
  };
}

function installedProviders(client) {
  client.registerNative("off", process.env.OPENFOOD_OFF_LIBRARY, JSON.stringify({
    user_agent: "OpenFood fixture/0.1 (contact@example.invalid)",
    endpoints: { product_base: endpoint, search_base: endpoint },
  }));
  client.registerNative("usda", process.env.OPENFOOD_USDA_LIBRARY, JSON.stringify({
    access: "proxy",
    base_url: `${endpoint}/fdc/v1`,
  }));
}

test("Rust normalizes canonical food and preserves declared integers", () => {
  const fixture = JSON.parse(readFileSync(new URL("../../../../tests/fixtures/common/food.json", import.meta.url)));
  fixture.identity.gtin = "036000291452";
  fixture.nutrition.sets[0].nutrients.protein.source = { index: "18446744073709551615" };
  const food = JSON.parse(addon.normalizeFoodJson(JSON.stringify(fixture)));
  assert.equal(food.identity.gtin, "00036000291452");
  assert.equal(food.nutrition.sets[0].nutrients.protein.source.index, "18446744073709551615");
  assert.equal(food.provenance.retrieved_at, fixture.provenance.retrieved_at);
  const serving = JSON.parse(addon.calculateNutrition(JSON.stringify(food.nutrition), 25, "g"));
  assert.equal(serving.nutrients.protein.value, 0);
  assert.equal(serving.nutrients.fat, undefined);
  assert.equal(addon.convertUnit(2, "kg", "g"), 2000);
  assert.throws(() => addon.convertUnit(2, "kg", "L"), isSdkError("unsupported_operation"));
});

test("independent provider handles register, dispatch and close", async () => {
  const client = new addon.Client();
  assert.equal(client.lifecycle, "created");
  installedProviders(client);
  try {
    assert.equal(client.lifecycle, "active");
    assert.deepEqual(JSON.parse(client.providersJson()).map((item) => item.id), ["off", "usda"]);
    assert.throws(() => client.registerNative("usda", "absent", "{}"), isSdkError("invalid_request", "duplicate_provider"));
    const lookups = await Promise.all(["off", "usda"].map((id) => client.getById(id, "fixture.invalid")));
    for (const [index, text] of lookups.entries()) {
      const response = JSON.parse(text);
      assert.deepEqual(response.items, []);
      assert.equal(response.provider_results[0].provider_id, ["off", "usda"][index]);
      assert.equal(response.provider_results[0].outcome.error.code, "invalid_request");
    }
    client.setProviderPriority("off", -2);
    assert.equal(JSON.parse(client.getProviderJson("off")).priority, -2);
    for (const invalid of [2 ** 32 + 1, 0.5, Infinity, NaN]) {
      assert.throws(() => client.setProviderPriority("off", invalid), isSdkError("invalid_request"));
      assert.equal(JSON.parse(client.getProviderJson("off")).priority, -2);
    }
    client.disableProvider("off");
    assert.equal(JSON.parse(client.getProviderJson("off")).enabled, false);
    client.enableProvider("off");
    assert.equal(JSON.parse(client.getProviderJson("off")).enabled, true);
    client.removeProvider("off");
    assert.equal(client.getProviderJson("off"), null);
    client.clearCache();
  } finally {
    await client.close();
  }
  assert.equal(client.lifecycle, "closed");
  await assert.rejects(client.search("oats"), isSdkError("client_closed"));
});

test("explicit cancellation settles watchers and cancels pre-admitted requests", async () => {
  const client = new addon.Client();
  installedProviders(client);
  const cancellation = new addon.Cancellation();
  try {
    const watch = cancellation.whenCancelled();
    assert.equal(cancellation.cancelled, false);
    cancellation.cancel();
    await watch;
    assert.equal(cancellation.cancelled, true);
    await assert.rejects(client.search("oats", undefined, cancellation), isSdkError("cancelled"));
  } finally {
    await client.close();
  }
});

test("host callbacks handle exact paged and batched data and custom ranking", { timeout: 10000 }, async () => {
  const queries = [];
  const ranker = async (request, cancellation) => {
    const { query, candidates } = JSON.parse(request);
    queries.push(query);
    assert.equal(cancellation.cancelled, false);
    assert(candidates.every((candidate) => candidate.food.description === undefined));
    return JSON.stringify({ status: "success", scores: candidates.map(({ priority }) =>
      priority > 0 ? "9223372036854775807" : "-9223372036854775808") });
  };
  const client = new addon.Client(JSON.stringify({ defaults: { ranking: "custom", profile: "basic" } }), ranker);
  try {
    client.registerHost("a", capabilities, hostProvider("a"));
    client.registerHost("b", capabilities, hostProvider("b"));
    client.setProviderPriority("b", 1);
    const page = await client.search("oats");
    const first = JSON.parse(page.resultJson);
    assert.equal(first.total_count, null);
    for (const { outcome } of first.provider_results) {
      assert.equal(outcome.total_count, "18446744073709551615");
    }
    assert.equal(first.items[0].primary.identity.provider_id, "b");
    assert.equal(first.items[0].alternatives[0].identity.provider_id, "a");
    const next = await page.nextPage();
    assert.equal(JSON.parse(next.resultJson).items[0].primary.name, "Oats 2");
    assert.equal(await next.nextPage(), null);
    const barcode = JSON.parse(await client.getByBarcode("036000291452"));
    assert.equal(barcode.items[0].primary.identity.provider_id, "b");
    assert.deepEqual(queries, ["oats", "oats", ""]);
    const byId = JSON.parse(await client.getById("a", "3"));
    assert.equal(byId.items[0].primary.name, "Oats 3");
    const batch = JSON.parse(await client.getBatch("a", ["3", "missing", "3"]));
    assert.deepEqual(batch.items.map(({ outcome }) => outcome.status), ["found", "not_found", "found"]);
  } finally {
    await client.close();
  }
});

test("callback errors stay typed and pending callbacks receive explicit cancellation", { timeout: 10000 }, async () => {
  const client = new addon.Client();
  const cancellation = new addon.Cancellation();
  let started;
  const start = new Promise((resolve) => { started = resolve; });
  let observed;
  const stopped = new Promise((resolve) => { observed = resolve; });
  try {
    client.registerHost("failure", capabilities, () => { throw new Error("private fixture value"); });
    const failure = JSON.parse(await client.search("oats").then((page) => page.resultJson));
    assert.equal(failure.provider_results[0].outcome.error.code, "parse");
    assert(!JSON.stringify(failure).includes("private fixture value"));
    client.removeProvider("failure");
    client.registerHost("held", capabilities, async (_request, token) => {
      started();
      await token.whenCancelled();
      observed(token.cancelled);
      return reply("search", { foods: [] });
    });
    const waiting = assert.rejects(client.search("oats", undefined, cancellation), isSdkError("cancelled"));
    await start;
    client.removeProvider("held");
    cancellation.cancel();
    await waiting;
    assert.equal(await stopped, true);
  } finally {
    cancellation.cancel();
    await client.close();
  }
});

test("close cancels an admitted HTTPS request", { timeout: 10000 }, async () => {
  const server = createServer();
  const connected = once(server, "connection");
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const base = `https://127.0.0.1:${server.address().port}`;
  const client = new addon.Client();
  let socket;
  try {
    client.registerNative("off", process.env.OPENFOOD_OFF_LIBRARY, JSON.stringify({
      user_agent: "OpenFood fixture/0.1 (contact@example.invalid)",
      endpoints: { product_base: base, search_base: base },
    }));
    const interrupted = assert.rejects(client.getById("off", "036000291452"), isSdkError("cancelled"));
    [socket] = await connected;
    await Promise.all([client.close(), interrupted]);
    assert.equal(client.lifecycle, "closed");
  } finally {
    socket?.destroy();
    await new Promise((resolve) => server.close(resolve));
    await client.close();
  }
});
