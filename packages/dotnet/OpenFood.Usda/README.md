# USDA FoodData Central for .NET

Install `OpenFood.Usda` from NuGet. Supply the API key through application
configuration and register the provider on an `OpenFoodClient`.

```csharp
using OpenFood;
using OpenFood.Usda;

await using var client = new OpenFoodClient();
new UsdaProvider(apiKey).Register(client);
var food = await client.GetByIdAsync(
    "usda", "171077", new QueryOptions { Profile = DataProfile.Nutrition });
```

The default profile returns identity, name, brands and provenance, so `nutrition`
is empty unless you request it. Select the nutrition profile as shown to include it.

Use `UsdaProvider.FromProxy(Uri)` with a compatible HTTPS proxy when a
distributed client would expose a confidential key. The proxy supplies the
upstream credentials.

FoodData Central data is available under CC0 1.0. Retain source attribution
and follow the API terms and quotas. [FoodData Central API guide](https://fdc.nal.usda.gov/api-guide/)
