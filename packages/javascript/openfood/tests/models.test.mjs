import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { inspect } from "node:util";
import { pathToFileURL } from "node:url";
import test from "node:test";

const modelPath = process.env.OPENFOOD_MODEL_MODULE;
const {
  decodeBatchResult,
  decodeFood,
  decodeLookupResult,
  decodeProviderInfo,
  decodeQueryOptions,
  decodeSdkError,
  decodeSearchResult,
  encodeBatchItem,
  encodeFood,
  encodeProviderCapabilities,
  encodeQueryOptions,
  encodeSdkError,
  getNutrient,
  nutrientIds,
  per100g,
  per100ml,
  perServing,
  SdkError,
  serving,
  standardNutrients,
  Unit,
} = await import(modelPath ? pathToFileURL(modelPath) : new URL("../dist/models.js", import.meta.url));

function fixture() {
  return JSON.parse(readFileSync(new URL("../../../../tests/fixtures/common/food.json", import.meta.url)));
}

test("food retains provenance, known zero, source payload and source keys", () => {
  const wire = fixture();
  wire.provenance.retrieved_at = "2026-01-02T03:04:05.125123456Z";
  wire.localization.variants.fr.ingredients_text = "Eau, avoine";
  wire.nutrition.sets[0].nutrients.protein.source = { index: "18446744073709551615" };
  wire.nutrition.sets[0].nutrients.protein.qualifier = { other: "controlled definition" };
  wire.nutrition.sets[0].nutrients.fat = null;
  wire.nutrition.sets[0].preparation = { other: "source preparation" };
  wire.extensions = JSON.parse(`{"fixture":{"__proto__":{"index":"001"},"total_count":"raw key"}}`);
  const food = decodeFood(wire);
  assert.equal(food.identity.gtin, "00036000291452");
  assert.equal(food.identity.externalId, "000123");
  assert.equal(food.provenance.retrievedAt, wire.provenance.retrieved_at);
  assert.equal(food.provenance.sourceUrl, "https://example.test/foods/000123");
  assert.equal(food.localization.variants.fr.ingredientsText, "Eau, avoine");
  const [standard, liquid, serving] = food.nutrition.sets;
  assert.equal(standard.unit.code, "g");
  assert.deepEqual(standard.preparation, { other: "source preparation" });
  const amounts = standardNutrients(standard);
  assert.equal(amounts.protein.value, 0);
  assert.equal(amounts.protein.source.index, (1n << 64n) - 1n);
  assert.deepEqual(amounts.protein.qualifier, { other: "controlled definition" });
  assert.equal(amounts.fat, undefined);
  assert.equal(amounts.calcium.value, 8);
  assert.equal(getNutrient(liquid, nutrientIds.protein).value, 51.248178375505404);
  assert.equal(getNutrient(serving, "fixture:unmapped").unit.code, "IU");
  assert.equal(getNutrient(serving, "constructor"), undefined);
  assert.deepEqual(food.allergens.traces, []);
  assert.deepEqual(food.additives, []);
  assert.equal(food.rawData, wire.raw_data);
  assert.equal(food.extensions.fixture.__proto__.index, "001");
  assert.equal(food.extensions.fixture.total_count, "raw key");
  assert.equal(food.extensions.fixture.constructor, undefined);
  assert.equal(({}).index, undefined);
  assert.equal(food.futureField, undefined);
  assert.ok(!inspect(food).includes("upstream"));
  assert.ok(!inspect(food).includes("raw key"));
  assert.throws(() => food.extensions.fixture.total_count = "changed", TypeError);
  assert.throws(() => food.nutrition.sets[0].nutrients.protein.value = 1, TypeError);

  const encoded = encodeFood(food);
  assert.equal(encoded.nutrition.sets[0].nutrients.protein.source.index, "18446744073709551615");
  assert.equal(encoded.nutrition.sets[0].nutrients.fat, undefined);
  assert.equal(encoded.raw_data, wire.raw_data);
  assert.deepEqual(encoded.extensions, wire.extensions);
  assert.deepEqual(decodeFood(JSON.parse(JSON.stringify(encoded))), food);
});

test("optional data preserves omission, explicit null and empty collections", () => {
  const wire = fixture();
  wire.ingredients = null;
  wire.brands = [];
  delete wire.media;
  const food = decodeFood(wire);
  assert.equal(food.ingredients, null);
  assert.deepEqual(food.brands, []);
  assert.ok(!Object.hasOwn(food, "media"));
  const encoded = encodeFood(food);
  assert.equal(encoded.ingredients, null);
  assert.ok(!Object.hasOwn(encoded, "media"));

  assert.equal(new Unit("provider:scoop").code, "provider:scoop");
  assert.ok(new Unit("g").equals(Unit.gram));
  assert.equal(new Unit("\ufeffg").code, "\ufeffg");
  assert.equal(JSON.stringify(Unit.microgram), '"µg"');
  for (const code of ["", "\u00a0g", "g\x85", "g\x00"]) {
    assert.throws(() => new Unit(code), TypeError);
  }
});

test("query options retain false, empty lists and untouched provider IDs", () => {
  const wire = {
    profile: "custom",
    fields: [],
    include_raw_data: false,
    fallback_languages: [],
    provider_priorities: JSON.parse('{"provider_one":0,"__proto__":-1}'),
    filters: { brand: "Fixture" },
    ignored_policy: "unknown",
  };
  const query = decodeQueryOptions(wire);
  assert.equal(query.includeRawData, false);
  assert.equal(query.providerPriorities.provider_one, 0);
  assert.equal(query.providerPriorities.__proto__, -1);
  assert.deepEqual(query.fallbackLanguages, []);
  const { ignored_policy: omitted, ...known } = wire;
  assert.deepEqual(encodeQueryOptions(query), known);
  assert.throws(() => encodeQueryOptions({ pageSize: 0 }), TypeError);
  assert.throws(() => decodeQueryOptions({ provider_priorities: { source: 2 ** 31 } }), TypeError);
});

test("results maintain ordering, not-found and exact counts with typed errors", () => {
  const error = {
    code: "rate_limit",
    message: "private upstream diagnostic",
    details: { retry_after_millis: "18446744073709551615", http_status: 429, private: "source" },
  };
  const partial = {
    provider_id: "fixture",
    outcome: { status: "partial", retrieved_count: 0, total_count: 0, error },
  };
  const foodGroup = { primary: fixture() };
  const search = decodeSearchResult({
    items: [foodGroup], total_count: "18446744073709551615", has_next_page: true,
    provider_results: [partial],
  });
  assert.equal(search.totalCount, (1n << 64n) - 1n);
  assert.equal(search.hasNextPage, true);
  assert.deepEqual(search.items[0].alternatives, []);
  const { outcome } = search.providerResults[0];
  assert.equal(outcome.totalCount, 0n);
  assert.ok(outcome.error instanceof SdkError);
  assert.equal(outcome.error.details.retryAfterMillis, (1n << 64n) - 1n);
  assert.ok(!outcome.error.message.includes("private"));
  assert.deepEqual(encodeSdkError(outcome.error), {
    code: "rate_limit", details: { http_status: 429, retry_after_millis: "18446744073709551615" },
  });
  assert.throws(() => decodeSdkError({ ...error, details: { retry_after_millis: 2 ** 53 } }), TypeError);
  assert.throws(() => decodeSdkError({ ...error, details: { retry_after_millis: "18446744073709551616" } }), TypeError);
  assert.throws(() => decodeSdkError({ ...error, details: { retry_after_millis: "1\n" } }), TypeError);
  assert.equal(decodeLookupResult({ items: [], provider_results: [partial] }).items.length, 0);

  const batch = decodeBatchResult({
    provider_id: "fixture",
    items: [
      { external_id: "missing", outcome: { status: "not_found" } },
      { external_id: "000123", outcome: { status: "found", food: fixture() } },
      { external_id: "missing", outcome: { status: "not_found" } },
    ],
  });
  assert.deepEqual(batch.items.map(({ externalId }) => externalId), ["missing", "000123", "missing"]);
  assert.deepEqual(encodeBatchItem(batch.items[0]), { external_id: "missing", outcome: { status: "not_found" } });
});

test("provider capabilities preserve independent source restrictions", () => {
  const capabilities = {
    text_search: true,
    barcode_lookup: false,
    id_lookup: true,
    batch_lookup: false,
    pagination: true,
    upstream_field_selection: false,
    filters: { brand: false, category: true, country: false },
    localization: { language: true, country: false },
    max_page_size: 50,
    max_batch_size: null,
    restrictions: { allow_caching: false, allow_raw_data: false, allow_extensions: true },
  };
  const provider = decodeProviderInfo({
    id: "fixture", enabled: false, priority: -1, status: "rate_limited", capabilities,
  });
  assert.equal(provider.enabled, false);
  assert.equal(provider.capabilities.restrictions.allowRawData, false);
  assert.equal(provider.capabilities.maxPageSize, 50);
  assert.equal(provider.capabilities.maxBatchSize, null);
  assert.deepEqual(encodeProviderCapabilities(provider.capabilities), capabilities);
});

test("model helpers, defaults, error messages and strict codecs maintain parity", () => {
  const wire = fixture();
  const decoded = decodeFood(wire);
  assert.equal(per100g(decoded.nutrition).unit.code, "g");
  assert.equal(per100ml(decoded.nutrition).unit.code, "mL");
  assert.equal(perServing(decoded.nutrition).servingId, "glass");
  assert.equal(serving(decoded.nutrition, "glass").basis, "serving");
  assert.equal(serving(decoded.nutrition, "missing"), undefined);

  // providerRecommended takes precedence over declaration order.
  const preferred = decodeFood({
    ...wire,
    nutrition: {
      sets: [
        { amount: 100, unit: "g", basis: "standard_amount", nutrients: { protein: { value: 1, unit: "g" } } },
        { amount: 100, unit: "g", basis: "standard_amount", provider_recommended: true, nutrients: { protein: { value: 2, unit: "g" } } },
      ],
    },
  });
  assert.equal(per100g(preferred.nutrition).nutrients.protein.value, 2);

  // Localization variants default to a frozen empty object and reject null.
  const omittedVariants = decodeFood({ ...wire, localization: { language: "en" } });
  assert.deepEqual(omittedVariants.localization.variants, Object.create(null));
  assert.throws(() => decodeFood({ ...wire, localization: { variants: null } }), TypeError);

  // Negative nutrients and reference amounts are rejected; -0 normalizes to +0; unknown basis/kind fall back.
  assert.ok(Object.is(decodeFood({
    ...wire,
    nutrition: { sets: [{ amount: -0, unit: "g", basis: "future_basis", nutrients: { protein: { value: -0, unit: "g", kind: "future_kind" } } }] },
  }).nutrition.sets[0].nutrients.protein.value, 0));
  const fallbackSet = decodeFood({
    ...wire,
    nutrition: { sets: [{ amount: -0, unit: "g", basis: "future_basis", nutrients: { protein: { value: 0, unit: "g", kind: "future_kind" } } }] },
  }).nutrition.sets[0];
  assert.equal(fallbackSet.basis, "unknown");
  assert.ok(Object.is(fallbackSet.amount, 0));
  assert.equal(fallbackSet.nutrients.protein.kind, "unknown");
  assert.throws(() => decodeFood({
    ...wire,
    nutrition: { sets: [{ nutrients: { protein: { value: -0.1, unit: "g" } } }] },
  }), TypeError);
  assert.throws(() => decodeFood({
    ...wire,
    nutrition: { sets: [{ amount: -1, unit: "g", nutrients: {} }] },
  }), TypeError);

  // Unit.equals handles null/non-Unit safely.
  assert.equal(Unit.gram.equals(null), false);
  assert.equal(Unit.gram.equals(undefined), false);
  assert.equal(Unit.gram.equals({ code: "g" }), false);

  // FallbackConfig round-trips and unknown keys are rejected on queryOptions encode.
  const encodedQuery = encodeQueryOptions({
    fallback: { enabled: true, providers: ["usda"], triggers: ["timeout", "provider_unavailable"], maxAttempts: 2 },
  });
  assert.deepEqual(decodeQueryOptions(encodedQuery).fallback, {
    enabled: true,
    providers: ["usda"],
    triggers: ["timeout", "provider_unavailable"],
    maxAttempts: 2,
  });
  const zeroAttempts = encodeQueryOptions({ fallback: { enabled: true, maxAttempts: 0 } });
  assert.equal(decodeQueryOptions(zeroAttempts).fallback.maxAttempts, 0);
  assert.throws(() => encodeQueryOptions({ fallback: { enabled: true, maxAttempts: -1 } }), TypeError);
  assert.throws(() => encodeQueryOptions({ unknownOption: true }), TypeError);

  // SdkError preserves invalidRequest reason in its message without leaking upstream text.
  const invalidErr = new SdkError("invalid_request", { invalidRequest: "empty_query" });
  assert.match(invalidErr.message, /empty query/);
  const decodedErr = decodeSdkError({
    code: "invalid_request",
    message: "upstream secret host.invalid",
    details: { invalid_request: "invalid_language" },
  });
  assert.match(decodedErr.message, /invalid language/);
  assert.ok(!decodedErr.message.includes("secret"));
});
