import {
  OpenFoodClient, per100g, per100ml, perServing, serving,
  type CircuitBreakerConfig, type FallbackConfig, type Nutrition, type RetryConfig,
} from "openfood";
import { OpenFoodFactsProvider } from "openfood-off";
import { UsdaProvider } from "openfood-usda";

const userAgent = "OpenFood fixture/0.1 (contact@example.invalid)";
const off = new OpenFoodFactsProvider({ userAgent });
const usda = UsdaProvider.withProxy({ baseUrl: "https://127.0.0.1/fdc/v1" });
const retry: RetryConfig = { maxRetries: 1, initialBackoff: 50, maxBackoff: 200 };
const circuitBreaker: CircuitBreakerConfig = { failureThreshold: 2, cooldown: 1_000 };
const fallback: FallbackConfig = { enabled: true, providers: ["usda"], triggers: ["timeout"], maxAttempts: 1 };
await using client = new OpenFoodClient({
  config: { resilience: { retry, circuitBreaker } },
  defaultOptions: { fallback },
  providers: [off, usda],
});
const checkNutrition = (nutrition: Nutrition) => [
  per100g(nutrition),
  per100ml(nutrition),
  perServing(nutrition),
  serving(nutrition, "30g"),
];
void checkNutrition;
void client;

// @ts-expect-error The provider requires both custom endpoints together.
new OpenFoodFactsProvider({ userAgent, productBase: "https://127.0.0.1" });

// @ts-expect-error Node OpenFoodClient rejects plain objects without capabilities.
new OpenFoodClient({ providers: [{ id: "not-a-provider" }] });
