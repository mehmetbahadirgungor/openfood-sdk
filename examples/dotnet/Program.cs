using OpenFood;

await using var client = new OpenFoodClient(null, [new Pantry()]);
using var page = await client.SearchAsync("oats");
foreach (var group in page.Result.Items)
{
    Console.WriteLine($"{group.Primary.Name} ({group.Primary.Identity.ProviderId})");
}

sealed class Pantry : IFoodProvider
{
    private static readonly Food[] Foods =
    [
        new(new FoodIdentity("pantry", "rolled-oats"), "Rolled oats", new Provenance("2026-01-01T00:00:00Z")),
        new(new FoodIdentity("pantry", "brown-rice"), "Brown rice", new Provenance("2026-01-01T00:00:00Z")),
    ];

    public string Id => "pantry";
    public ProviderCapabilities Capabilities => new() { TextSearch = true };

    public Task<ProviderSearchPage> SearchAsync(ProviderSearchRequest request, ProviderContext context)
    {
        var matches = Foods
            .Where(food => food.Name.Contains(request.Query, StringComparison.OrdinalIgnoreCase))
            .Take((int)request.PageSize)
            .ToArray();
        return Task.FromResult(new ProviderSearchPage(matches, TotalCount: (ulong)matches.Length));
    }
}
