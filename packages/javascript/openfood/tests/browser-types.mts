import {
  encodeFood, initializeOpenFood, normalizeFoodJson, OpenFoodClient, per100g,
  type FallbackConfig, type FoodProvider, type JsonValue, type RetryConfig,
} from "openfood/browser";
import { OpenFoodFactsProvider } from "openfood-off/browser";
import { UsdaProvider, type UsdaProxyOptions } from "openfood-usda/browser";

await initializeOpenFood();
const proxyOptions: UsdaProxyOptions = { baseUrl: "https://example.invalid/fdc/v1" };
const providers = await Promise.all([
  OpenFoodFactsProvider.create({ userAgent: "Pantry/0.1 (support@example.invalid)" }),
  UsdaProvider.withProxy(proxyOptions),
]);
const pantry: FoodProvider = { id: "pantry", capabilities: { textSearch: true }, search: () => ({ foods: [] }) };
const retry: RetryConfig = { maxRetries: 1 };
const fallback: FallbackConfig = { enabled: true, providers: ["usda"] };
await using client = new OpenFoodClient({
  config: { resilience: { retry } },
  defaultOptions: { fallback },
  providers: [...providers, pantry],
});
void per100g;
const encodedFood: JsonValue = encodeFood(normalizeFoodJson("{}"));
void encodedFood;
void client;

// @ts-expect-error Browser OpenFoodClient rejects plain objects without capabilities.
new OpenFoodClient({ providers: [{ id: "not-a-provider" }] });
