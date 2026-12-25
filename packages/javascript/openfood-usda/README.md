# USDA FoodData Central for Node.js

```bash
npm install openfood openfood-usda
```

Keep your API key
in application configuration and pass it to `UsdaProvider`.

```js
import { OpenFoodClient } from "openfood";
import { UsdaProvider } from "openfood-usda";

export async function getFood(id, apiKey) {
  const client = new OpenFoodClient({ providers: [new UsdaProvider({ apiKey })] });
  try {
    return await client.getById(id, { provider: "usda", profile: "nutrition" });
  } finally {
    await client.close();
  }
}
```

The default profile returns identity, name, brands and provenance, so `nutrition`
is empty unless you request it. Select the nutrition profile as shown to include it.

Use `UsdaProvider.withProxy({ baseUrl })` with a trusted HTTPS service that
implements the FoodData Central v1 routes and supplies its own upstream key.

FoodData Central data is available under CC0 1.0. Retain source attribution
and consult the [FoodData Central API guide](https://fdc.nal.usda.gov/api-guide/).

## Browser use

Import `UsdaProvider` from `openfood-usda/browser` and await
`UsdaProvider.withProxy({ baseUrl })`. Use a trusted HTTPS proxy implementing
the FoodData Central v1 routes and permitting your application's origin.
The proxy adds upstream credentials on the server.
