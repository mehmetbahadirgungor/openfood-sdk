# OpenFood SDK for JavaScript and TypeScript

The `openfood` package provides a typed asynchronous client backed by the
shared Rust SDK. The Node.js package uses a prebuilt native addon.

```bash
npm install openfood openfood-off openfood-usda
```

```js
import { OpenFoodClient, per100g } from "openfood";
import { OpenFoodFactsProvider } from "openfood-off";

const client = new OpenFoodClient({
  providers: [new OpenFoodFactsProvider({ userAgent: "MyApp/1.0 (me@example.com)" })],
});
try {
  const result = await client.getByBarcode("3017620422003", { profile: "nutrition" });
  const { name, nutrition } = result.items[0].primary;
  console.log(name, per100g(nutrition)?.nutrients.energy_kcal);
} finally {
  await client.close();
}
```

The default profile returns identity, name, brands and provenance, so `nutrition`
is empty unless you request it. Select the nutrition profile as shown to include it.

Register an application-owned `FoodProvider` to search a local pantry or other
data source. Declare its capabilities so the client can route requests and
preserve source restrictions. Use an `AbortSignal` to cancel a request and
call `close()` when the client is finished. The signal supplied to a provider
or ranker describes that attempt, and aborts when the attempt ends.

Custom rankers return one signed 64-bit `bigint` score per projected candidate
in request order. Select `ranking: "custom"` to enable the configured ranker.
SDK totals and source indexes are also represented as `bigint`.

Set client defaults, cache bounds and resilience in `ClientOptions.config`.
Pass provider-specific overrides as the second argument to `registerProvider`.
Durations use whole milliseconds. Node.js writes redacted diagnostics to
standard error. Select a level with `config.logLevel` or use `"none"` to disable
the diagnostic output for a client.

In a browser, import from `openfood/browser` and await `initializeOpenFood()`
before creating a client. Serve the package's `wasm` assets alongside its
JavaScript modules. Configure your bundler or import map to resolve package
imports. Browser diagnostics use the local console. Lookup endpoints must
permit the application's origin through CORS.
