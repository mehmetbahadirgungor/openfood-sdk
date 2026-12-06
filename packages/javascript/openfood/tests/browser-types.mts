import { initializeOpenFood, OpenFoodClient, type FoodProvider } from "openfood/browser";
import { OpenFoodFactsProvider } from "openfood-off/browser";
import { UsdaProvider } from "openfood-usda/browser";

await initializeOpenFood();
const providers = await Promise.all([
  OpenFoodFactsProvider.create({ userAgent: "Pantry/0.1 (support@example.invalid)" }),
  UsdaProvider.withProxy({ baseUrl: "https://example.invalid/fdc/v1" }),
]);
const pantry: FoodProvider = { id: "pantry", capabilities: { textSearch: true }, search: () => ({ foods: [] }) };
const client = new OpenFoodClient({ providers: [...providers, pantry] });
await client.close();
