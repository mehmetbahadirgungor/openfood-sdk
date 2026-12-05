import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import test from "node:test";

const require = createRequire(import.meta.url);
const addon = require(process.env.OPENFOOD_NODE_ADDON);
const endpoint = "https://127.0.0.1:9";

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
