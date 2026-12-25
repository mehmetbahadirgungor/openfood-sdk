# OpenFood for .NET

```bash
dotnet add package OpenFood
dotnet add package OpenFood.Off   # Open Food Facts
dotnet add package OpenFood.Usda  # USDA FoodData Central
```

The SDK targets .NET 10. The packages include the native libraries for Windows,
Linux and macOS on x64 and ARM64.

```csharp
using OpenFood;
using OpenFood.Off;

await using var client = new OpenFoodClient();
new OpenFoodFactsProvider("MyApp/1.0 (me@example.com)").Register(client);

var options = new QueryOptions { Profile = DataProfile.Nutrition };
var product = await client.GetByBarcodeAsync("3017620422003", options);
foreach (var group in product.Items)
{
    Console.WriteLine($"{group.Primary.Name}: {group.Primary.Nutrition?.Per100g?.EnergyKcal?.Value} kcal per 100 g");
}
```

The default profile returns identity, name, brands and provenance, so `nutrition`
is empty unless you request it. Select the nutrition profile as shown to include it.

Use `CloseAsync()` or `await using` to cancel outstanding work and dispose
of registrations. `SearchPage` owns its continuation and should be disposed
when the caller is done paging. Individual requests accept a cancellation
token. SDK failures expose an `ErrorCode` and structured details.

The SDK code is available under the MIT or Apache-2.0 license. Data and
media retain source provenance and licensing terms.
