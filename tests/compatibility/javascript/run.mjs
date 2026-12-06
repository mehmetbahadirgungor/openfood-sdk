import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  OpenFoodClient, normalizeFoodJson, per100g, standardNutrients,
} from "openfood";
import { OpenFoodFactsProvider } from "openfood-off";
import { UsdaProvider } from "openfood-usda";

const base = process.env.OPENFOOD_COMPAT_BASE_URL;
const expPath = process.env.OPENFOOD_COMPAT_EXPECTED ?? "tests/compatibility/expected.json";
const exp = JSON.parse(readFileSync(expPath, "utf8"));

const commonFood = normalizeFoodJson(readFileSync(exp.common_food_fixture, "utf8"));
assert.equal(commonFood.name, exp.common_food_name);
assert.equal(commonFood.identity.gtin, exp.common_food_gtin);

const clientConfig = {
  resilience: { timeout: 10000, retry: { maxRetries: 0 } },
  logLevel: "none",
};
const client = new OpenFoodClient({
  config: clientConfig,
  providers: [
    new OpenFoodFactsProvider({
      userAgent: "OpenFood Compatibility/0.1 (contact@example.invalid)",
      productBase: `${base}/off`,
      searchBase: `${base}/off`,
    }),
    UsdaProvider.withProxy({ baseUrl: `${base}/usda/fdc/v1` }),
  ],
});

try {
  const offLookup = await client.getByBarcode(exp.off_barcode, {
    providers: ["off"],
    profile: "nutrition",
  });
  const offFood = offLookup.items[0].primary;
  assert.equal(offFood.identity.providerId, "off");
  assert.equal(offFood.name, exp.off_name);
  assert.equal(offFood.provenance.license, exp.off_license);
  const set = per100g(offFood.nutrition);
  assert.equal(set.basis, "standard_amount");
  const offNutrients = standardNutrients(set);
  assert.equal(offNutrients.protein.value, exp.off_protein_g);
  assert.equal(offNutrients.energyKcal.value, exp.off_energy_kcal);
  assert.equal(offNutrients.energyKj.value, exp.off_energy_kj);

  const usdaLookup = await client.getById(exp.usda_id, {
    provider: "usda",
    profile: "nutrition",
  });
  const usdaFood = usdaLookup.items[0].primary;
  assert.equal(usdaFood.identity.providerId, "usda");
  assert.equal(usdaFood.name, exp.usda_name);
  assert.equal(usdaFood.provenance.license, exp.usda_license);
  const usdaNutrients = standardNutrients(per100g(usdaFood.nutrition));
  assert.equal(usdaNutrients.protein.value, exp.usda_protein_g);
  assert.equal(usdaNutrients.fat, undefined);
  assert.equal(usdaNutrients.energyKcal, undefined);
  assert.equal(usdaNutrients.energyAtwaterGeneral.value, exp.usda_energy_atwater_general);
  assert.equal(usdaNutrients.energyAtwaterSpecific.value, exp.usda_energy_atwater_specific);

  const batch = await client.getBatch([exp.usda_batch_id], { provider: "usda" });
  assert.equal(batch.items[0].outcome.food.name, exp.usda_batch_name);

  const page = await client.search(exp.search_query, { pageSize: 5 });
  assert(page.items.length >= 2);
  assert(page.providerResults.every((r) => r.outcome.status !== "failed"));
  const providersSeen = new Set(page.items.map((g) => g.primary.identity.providerId));
  assert(providersSeen.has("off") && providersSeen.has("usda"));
} finally {
  await client.close();
}

for (const [prefix, expectedCode, expectedRetry] of [
  ["err-429", "rate_limit", 5000n],
  ["err-503", "provider_unavailable", undefined],
  ["err-parse", "parse", undefined],
]) {
  const errClient = new OpenFoodClient({
    config: clientConfig,
    providers: [
      new OpenFoodFactsProvider({
        userAgent: "OpenFood Compatibility/0.1 (contact@example.invalid)",
        productBase: `${base}/${prefix}`,
        searchBase: `${base}/${prefix}`,
      }),
    ],
  });
  try {
    const res = await errClient.getByBarcode(exp.off_barcode);
    const err = res.providerResults[0].outcome.error;
    assert.equal(err.code, expectedCode);
    assert.equal(err.details?.retryAfterMillis, expectedRetry);
  } finally {
    await errClient.close();
  }
}

console.log("PASS JavaScript compatibility runner");
