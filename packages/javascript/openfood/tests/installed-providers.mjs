import assert from "node:assert/strict";
import { inspect } from "node:util";
import { OpenFoodClient, SdkError } from "openfood";

const selection = process.argv[2];
const endpoint = "https://127.0.0.1:9";
const providers = [];

if (selection === "off" || selection === "both") {
  const { OpenFoodFactsProvider } = await import("openfood-off");
  const userAgent = "OpenFood fixture/0.1 (contact@example.invalid)";
  assert.throws(() => new OpenFoodFactsProvider(null), { code: "invalid_request" });
  assert.throws(() => new OpenFoodFactsProvider({ userAgent, extra: true }), { code: "invalid_request" });
  assert.throws(() => new OpenFoodFactsProvider({ userAgent, productBase: endpoint }), { code: "invalid_request" });
  assert.throws(() => new OpenFoodClient({
    providers: [new OpenFoodFactsProvider({
      userAgent,
      productBase: "http://example.invalid",
      searchBase: endpoint,
    })],
  }), { code: "invalid_request" });
  providers.push(new OpenFoodFactsProvider({ userAgent, productBase: endpoint, searchBase: endpoint }));
} else {
  await assert.rejects(import("openfood-off"), { code: "ERR_MODULE_NOT_FOUND" });
}

if (selection === "usda" || selection === "both") {
  const { UsdaProvider } = await import("openfood-usda");
  assert.throws(() => new UsdaProvider(null), { code: "invalid_request" });
  assert.throws(() => new UsdaProvider({ apiKey: "k", extra: true }), { code: "invalid_request" });
  assert.throws(() => UsdaProvider.withProxy({ baseUrl: endpoint, extra: true }), { code: "invalid_request" });
  const key = "synthetic-key-for-redaction";
  const direct = new UsdaProvider({ apiKey: key });
  assert(!JSON.stringify(direct).includes(key));
  assert(!inspect(direct, { showHidden: true }).includes(key));
  const configured = new OpenFoodClient({ providers: [direct] });
  try {
    assert.equal(configured.getProvider("usda").id, "usda");
  } finally {
    await configured.close();
  }
  assert.throws(() => new OpenFoodClient({ providers: [new UsdaProvider({ apiKey: " " })] }), { code: "authentication" });
  assert.throws(() => new OpenFoodClient({
    providers: [UsdaProvider.withProxy({ baseUrl: "http://example.invalid/fdc/v1" })],
  }), { code: "invalid_request" });
  providers.push(UsdaProvider.withProxy({ baseUrl: `${endpoint}/fdc/v1` }));
} else {
  await assert.rejects(import("openfood-usda"), { code: "ERR_MODULE_NOT_FOUND" });
}

const client = new OpenFoodClient({ providers });
try {
  assert.deepEqual(client.providers.map(({ id }) => id), providers.map(({ id }) => id));
  for (const provider of providers) {
    assert.equal(client.getProvider(provider.id).capabilities.idLookup, true);
    const result = await client.getById("fixture.invalid", { provider: provider.id });
    const item = result.providerResults[0];
    assert.equal(item.providerId, provider.id);
    assert(item.outcome.error instanceof SdkError);
    assert.equal(item.outcome.error.code, "invalid_request");
    client.removeProvider(provider.id);
    assert.equal(client.getProvider(provider.id), null);
  }
} finally {
  await client.close();
}

console.log(`Installed npm provider fixture passed (${selection}).`);
