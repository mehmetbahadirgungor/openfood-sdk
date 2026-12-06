# Open Food Facts for .NET

Install `OpenFood.Off` from NuGet and register it on an `OpenFoodClient`.
Supply an application name, version and contact address or URL.

```csharp
using OpenFood;
using OpenFood.Off;

await using var client = new OpenFoodClient();
new OpenFoodFactsProvider("ExamplePantry/1.0 (pantry@example.invalid)").Register(client);
var product = await client.GetByBarcodeAsync("036000291452");
```

The provider defaults to Product Opener and Search-a-licious. Use
`OpenFoodFactsEndpoints` for compatible HTTPS endpoints.

Preserve attribution and follow the ODbL for the database. Images and
other assets can carry separate licenses. [Open Food Facts terms of use](https://world.openfoodfacts.org/terms-of-use)
