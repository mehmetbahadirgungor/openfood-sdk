import { OpenFoodClient } from "openfood";
import { OpenFoodFactsProvider } from "openfood-off";
import { UsdaProvider } from "openfood-usda";

const userAgent = "OpenFood fixture/0.1 (contact@example.invalid)";
const off = new OpenFoodFactsProvider({ userAgent });
const usda = UsdaProvider.withProxy({ baseUrl: "https://127.0.0.1/fdc/v1" });
const client = new OpenFoodClient({ providers: [off, usda] });
await client.close();

// @ts-expect-error The provider requires both custom endpoints together.
new OpenFoodFactsProvider({ userAgent, productBase: "https://127.0.0.1" });
