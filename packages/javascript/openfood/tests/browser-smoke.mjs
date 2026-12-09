import {
  calculateNutrition, convertUnit, encodeFood, initializeOpenFood, normalizeFoodJson,
  OpenFoodClient, per100g, per100ml, perServing, SdkError, Unit,
} from "openfood/browser";

function check(condition, message) {
  if (!condition) throw new Error(message);
}

const realFetch = fetch.bind(globalThis);
const local = (path) => realFetch(new URL(path, location.href)).then((response) => response.text());
let blockProduct = false;
let didStart;
let didAbort;
const productStarted = new Promise((resolve) => { didStart = resolve; });
const productAborted = new Promise((resolve) => { didAbort = resolve; });

async function checkDiagnostics() {
  const levels = ["debug", "error", "warn", "info"];
  const original = Object.fromEntries(levels.map((level) => [level, console[level]]));
  const messages = Object.fromEntries(levels.map((level) => [level, []]));
  async function query(id, logLevel, failure) {
    const client = new OpenFoodClient({ config: { logLevel }, providers: [{
      id, capabilities: { idLookup: true },
      getById(externalId) {
        if (failure !== null) throw new SdkError(failure);
        return {
          identity: { providerId: id, externalId },
          name: "Diagnostic fixture",
          provenance: { retrievedAt: "2026-01-01T00:00:00Z" },
        };
      },
    }] });
    try { return await client.getById("private-record-fixture", { provider: id }); }
    finally { await client.close(); }
  }
  for (const level of levels) console[level] = (message) => messages[level].push(message);
  try {
    await Promise.all([
      query("audible", "debug", "authentication"),
      query("quiet", "none", "authentication"),
      query("unavailable", "warning", "provider_unavailable"),
      query("successful", "info", null),
    ]);
  } finally {
    Object.assign(console, original);
  }
  check(/food provider selected.*provider="audible"/.test(messages.debug.join("\n")), "browser debug diagnostics");
  check(/provider="audible" code="authentication"/.test(messages.error.join("\n")), "browser error diagnostics");
  check(/provider="unavailable" code="provider_unavailable"/.test(messages.warn.join("\n")), "browser warning diagnostics");
  check(/food provider call completed.*provider="successful"/.test(messages.info.join("\n")), "browser info diagnostics");
  check(!/quiet|private-record-fixture/.test(Object.values(messages).flat().join("\n")), "browser diagnostics leaked input or ignored the selected level");

  // Some hosts wrap developer-console access. A failing lookup must not break an SDK call.
  const descriptor = Object.getOwnPropertyDescriptor(globalThis, "console");
  let consoleReads = 0;
  Object.defineProperty(globalThis, "console", { configurable: true, get() {
    consoleReads++;
    throw new Error("Console unavailable");
  } });
  try {
    const result = await query("console-unavailable", "info", null);
    check(result.items[0].primary.name === "Diagnostic fixture", "lookup must survive console failure");
  } finally {
    Object.defineProperty(globalThis, "console", descriptor);
  }
  check(consoleReads > 0, "fixture must exercise the failed console lookup");
}

async function smoke() {
  const [product, foundation] = await Promise.all([local("product.json"), local("foundation-detail.json")]);
  globalThis.fetch = async (input, options) => {
    const request = new Request(input, options);
    const target = new URL(request.url);
    if (target.hostname === "off.fixture.invalid") {
      check(target.pathname.includes("/product/"), "expected an OFF product request");
      if (blockProduct) {
        return new Promise((_resolve, reject) => {
          request.signal.addEventListener("abort", () => {
            didAbort();
            reject(new DOMException("Cancelled", "AbortError"));
          }, { once: true });
          didStart();
        });
      }
      return new Response(product);
    }
    if (target.hostname === "usda.fixture.invalid") {
      check(target.pathname.endsWith("/food/90001"), "expected a USDA food request");
      check(!target.searchParams.has("api_key"), "browser provider exposed a credential");
      return new Response(foundation);
    }
    return realFetch(input, options);
  };

  const wrongModule = new Uint8Array([0, 97, 115, 109, 1, 0, 0, 0]);
  const incompatible = await initializeOpenFood(wrongModule).then(
    () => false, (error) => error instanceof SdkError && error.code === "unsupported_operation",
  );
  check(incompatible, "incompatible WASM module should fail before initialization");
  await Promise.all([initializeOpenFood(), initializeOpenFood()]);
  await checkDiagnostics();
  check(convertUnit(2, Unit.kilogram, Unit.gram) === 2_000, "Rust unit conversion");
  const { OpenFoodFactsProvider } = await import("openfood-off/browser");
  const off = await OpenFoodFactsProvider.create({
    userAgent: "OpenFood fixture/0.1 (contact@example.invalid)",
    productBase: "https://off.fixture.invalid",
    searchBase: "https://off.fixture.invalid",
  });
  const pantryFood = (id) => ({
    identity: { providerId: "pantry", externalId: id },
    name: "Pantry oats", provenance: { retrievedAt: "2026-01-01T00:00:00Z" },
  });
  const pantry = {
    id: "pantry",
    capabilities: { textSearch: true, idLookup: true, pagination: true, localization: { language: true } },
    getById(id) {
      return id === "missing" ? null : pantryFood(id);
    },
    search({ cursor }, { query }) {
      check(query.language === "tr", "registration defaults were lost");
      return {
        foods: [pantryFood(cursor ?? "one")],
        totalCount: (1n << 64n) - 1n,
        ...(cursor === undefined && { nextCursor: "two" }),
      };
    },
  };
  const client = new OpenFoodClient({
    providers: [off],
    config: { defaults: { language: "en" }, logLevel: "none" },
    ranker: async ({ candidates }) => candidates.map(() => -(1n << 63n)),
  });
  try {
    client.registerProvider(pantry, { defaults: { language: "tr" } });
    client.disableProvider("pantry");
    check(client.getProvider("pantry")?.enabled === false, "browser provider disabled");
    client.enableProvider("pantry");
    client.setProviderPriority("pantry", 7);
    const registeredPantry = client.providers.find(({ id }) => id === "pantry");
    check(registeredPantry?.enabled && registeredPantry.priority === 7, "browser registry preserves enablement and priority");
    client.clearCache();
    const batch = await client.getBatch(["one", "missing", "one"], { provider: "pantry" });
    check(
      batch.items.map(({ outcome }) => outcome.status).join(",") === "found,not_found,found",
      "browser batch preserves duplicate inputs and missing outcomes",
    );
    const page = await client.search("oats", { providers: ["pantry"], deduplicate: false, ranking: "custom" });
    check(page.totalCount === (1n << 64n) - 1n, "full-width provider total");
    const next = await page.nextPage();
    check(next.items[0].primary.identity.externalId === "two", "provider continuation");
    check(await next.nextPage() === null, "exhausted continuation");
    check(!performance.getEntriesByType("resource").some(({ name }) => name.includes("openfood_usda_web_bg.wasm")), "USDA loaded before installation into the client");
    const barcode = await client.getByBarcode("036000291452", { providers: ["off"] });
    check(barcode.items[0].primary.name === "Fixture oat drink", "OFF fixture record");

    const { UsdaProvider } = await import("openfood-usda/browser");
    let directRejected = false;
    try {
      new UsdaProvider({ apiKey: "public-browser-secret" });
    } catch (error) {
      directRejected = error instanceof SdkError && error.code === "unsupported_operation";
    }
    check(directRejected, "browser UsdaProvider constructor must reject direct construction");
    let invalidRejected = false;
    try {
      await client.search(123);
    } catch (error) {
      invalidRejected = error instanceof SdkError && error.code === "invalid_request";
    }
    check(invalidRejected, "browser search must validate string query before wasm-bindgen coercion");

    client.registerProvider(await UsdaProvider.withProxy({ baseUrl: "https://usda.fixture.invalid/fdc/v1" }));
    const result = await client.getById("90001", { provider: "usda", profile: "full" });
    const food = result.items[0].primary;
    check(food.name === "Synthetic foundation oats", "USDA fixture record");
    check(food.nutrition.sets[0].nutrients.protein.value === 0, "zero protein was lost");
    check(per100g(food.nutrition)?.nutrients.protein.value === 0, "per100g browser helper");
    check(per100ml(food.nutrition) === undefined && perServing(food.nutrition) === undefined, "per100ml/perServing browser helper");

    // Public encodeFood / normalizeFoodJson / calculateNutrition round-trip in browser.
    const reEncoded = normalizeFoodJson(JSON.stringify(encodeFood(food)));
    check(reEncoded.identity.externalId === "90001", "browser encodeFood round trip");
    check(calculateNutrition(food.nutrition, 200, Unit.gram).nutrients.protein.value === 0, "browser calculateNutrition");

    // FR-028 fallback in browser/WASM (and maxAttempts: 0 parity).
    const fallbackResult = await client.getByBarcode("036000291452", {
      providers: ["pantry"],
      fallback: { enabled: true, providers: ["off"], triggers: ["unsupported_operation"] },
    });
    check(fallbackResult.items[0].primary.identity.providerId === "off", "browser FR-028 fallback");
    const zeroFallback = await client.getByBarcode("036000291452", {
      providers: ["pantry"],
      fallback: { enabled: true, providers: ["off"], triggers: ["unsupported_operation"], maxAttempts: 0 },
    });
    check(zeroFallback.items.length === 0, "browser maxAttempts: 0 disables fallback");

    // Cross-realm AbortSignal from an iframe must be accepted.
    const iframe = document.createElement("iframe");
    document.body.appendChild(iframe);
    try {
      const foreignController = new iframe.contentWindow.AbortController();
      foreignController.abort();
      const foreignCancelled = await client.getByBarcode("036000291452", {
        providers: ["off"], bypassCache: true, signal: foreignController.signal,
      }).then(() => false, (error) => error instanceof SdkError && error.code === "cancelled");
      check(foreignCancelled, "cross-realm iframe AbortSignal");
    } finally {
      iframe.remove();
    }

    blockProduct = true;
    const controller = new AbortController();
    const cancelled = client.getByBarcode("036000291452", {
      providers: ["off"], bypassCache: true, signal: controller.signal,
    }).then(() => false, (error) => error instanceof SdkError && error.code === "cancelled");
    await productStarted;
    controller.abort();
    check(await cancelled, "request cancellation");
    await productAborted;
    client.removeProvider("off");
    check(client.getProvider("off") === null, "provider removal");
  } finally {
    await client.close();
  }
  check(client.lifecycle === "closed", "client lifecycle");
}

let result = "PASS OpenFood JavaScript browser SDK";
try {
  await smoke();
} catch (error) {
  result = `FAIL OpenFood JavaScript browser SDK: ${error.stack ?? error}`;
} finally {
  globalThis.fetch = realFetch;
  await realFetch("/verification", { method: "POST", body: result });
}
