import { stagingSettings } from "./settings.mjs";

const button = document.getElementById("run");
const javascript = document.getElementById("js");
const dart = document.getElementById("dart");

async function javascriptChecks(config) {
  const { initializeOpenFood, OpenFoodClient } = await import("./node_modules/openfood/browser.mjs");
  const { OpenFoodFactsProvider } = await import("./node_modules/openfood-off/browser.mjs");
  const { UsdaProvider } = await import("./node_modules/openfood-usda/browser.mjs");
  await initializeOpenFood();
  const client = new OpenFoodClient({
    config: { resilience: { timeout: 8000, retry: { maxRetries: 0 } }, logLevel: "none" },
    providers: [
      await OpenFoodFactsProvider.create({
        userAgent: config.offAppId, productBase: config.offProductBase, searchBase: config.offSearchBase,
      }),
      await UsdaProvider.withProxy({ baseUrl: config.usdaProxyBase }),
    ],
  });
  try {
    const checks = [
      ["off", () => client.getByBarcode(config.offBarcode, { providers: ["off"] })],
      ["off", () => client.search(config.offQuery, { pageSize: 1, providers: ["off"] })],
      ["usda", () => client.getById(config.usdaFoodId, { provider: "usda" })],
      ["usda", () => client.search(config.usdaQuery, { pageSize: 1, providers: ["usda"] })],
    ];
    const passed = [];
    for (const [provider, operation] of checks) {
      try {
        const result = await operation();
        passed.push(result.items.some(({ primary }) => primary.identity.providerId === provider && primary.name));
      } catch {
        passed.push(false);
      }
    }
    return passed.every(Boolean);
  } finally {
    await client.close();
  }
}

async function dartChecks(config) {
  const modules = await Promise.all([
    import("./pkg/openfood_bootstrap.mjs"),
    import("./pkg/openfood_off_bootstrap.mjs"),
    import("./pkg/openfood_usda_bootstrap.mjs"),
  ]);
  await Promise.all(modules.map(({ ready }) => ready));
  globalThis.openfoodM12Setting = (key) => config[key];
  const completed = new Promise((resolve) => {
    globalThis.openfoodM12DartResult = resolve;
  });
  const script = document.createElement("script");
  script.src = "./main.dart.js";
  document.head.append(script);
  return completed;
}

button.addEventListener("click", async () => {
  button.disabled = true;
  let config;
  try {
    const response = await fetch("./staging-settings.json", { cache: "no-store" });
    config = stagingSettings(await response.json());
  } catch {
    javascript.textContent = "FAIL staging settings";
    dart.textContent = "Dart checks skipped because staging settings are invalid";
    return;
  }
  for (const [label, status, run] of [
    ["JavaScript", javascript, javascriptChecks],
    ["Dart", dart, dartChecks],
  ]) {
    let deadline;
    try {
      const result = await Promise.race([
        run(config),
        new Promise((resolve) => { deadline = setTimeout(() => resolve(false), 45000); }),
      ]);
      status.textContent = (result ? "PASS " : "FAIL ") + label + " staging lookup and search";
    } catch {
      status.textContent = "FAIL " + label + " staging initialization";
    } finally {
      clearTimeout(deadline);
    }
  }
});
