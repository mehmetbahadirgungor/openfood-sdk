# OpenFood for .NET

Install `OpenFood` with NuGet. The SDK targets .NET 10. Add
`OpenFood.Off` for Open Food Facts or `OpenFood.Usda` for FoodData Central.
The providers install independently and register into the application-owned
client. The archives produced by `scripts/package/dotnet.sh` include native
libraries for their build host.

```csharp
using OpenFood;

static async Task<IReadOnlyList<FoodGroup>> FindOatsAsync(IFoodProvider provider, CancellationToken cancellation)
{
    await using var client = new OpenFoodClient();
    client.Register(provider);
    using var page = await client.SearchAsync("rolled oats", new QueryOptions { Profile = DataProfile.Nutrition }, cancellation);
    return page.Result.Items;
}
```

Use `CloseAsync()` or `await using` to cancel outstanding work and dispose
of registrations. `SearchPage` owns its continuation and should be disposed
when the caller is done paging. Individual requests accept a cancellation
token. SDK failures expose an `ErrorCode` and structured details.

The SDK code is available under the MIT or Apache-2.0 license. Data and
media retain source provenance and licensing terms.
