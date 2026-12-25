# Open Food Facts for Node.js

```bash
npm install openfood openfood-off
```

Use your
application name, version and contact address or URL in `userAgent`.

```js
import { OpenFoodClient } from "openfood";
import { OpenFoodFactsProvider } from "openfood-off";

const client = new OpenFoodClient({
  providers: [new OpenFoodFactsProvider({
    userAgent: "ExamplePantry/1.0 (pantry@example.invalid)",
  })],
});
try {
  const result = await client.search("rolled oats", { profile: "nutrition" });
  for (const { primary } of result.items) {
    console.log(primary.name, primary.nutrition);
  }
} finally {
  await client.close();
}
```

The default profile returns identity, name, brands and provenance, so `nutrition`
is empty unless you request it. Select the nutrition profile as shown to include it.

The default endpoints are Product Opener and Search-a-licious. Pass both
`productBase` and `searchBase` to use compatible HTTPS endpoints.

Preserve source attribution when reusing results. The database is available
under the ODbL. Images and other assets have separate terms. See the
[Open Food Facts licensing guide](https://openfoodfacts.github.io/documentation/docs/Product-Opener/api/tutorials/license-be-on-the-legal-side/).

## Browser use

Import `OpenFoodFactsProvider` from `openfood-off/browser` and await
`OpenFoodFactsProvider.create(options)` before registering it. The provider
loads its own WebAssembly asset. Use an HTTPS endpoint that permits your
application's origin through CORS.
