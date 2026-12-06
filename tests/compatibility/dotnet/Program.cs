using System.Text.Json;
using OpenFood;
using OpenFood.Off;
using OpenFood.Usda;

static void Check(bool condition, string message)
{
    if (!condition) throw new InvalidOperationException($"C# compatibility assertion failed: {message}");
}

var baseUrl = Environment.GetEnvironmentVariable("OPENFOOD_COMPAT_BASE_URL")
    ?? throw new InvalidOperationException("missing OPENFOOD_COMPAT_BASE_URL");
var expPath = Environment.GetEnvironmentVariable("OPENFOOD_COMPAT_EXPECTED")
    ?? "tests/compatibility/expected.json";
using var expDoc = JsonDocument.Parse(File.ReadAllText(expPath));
var exp = expDoc.RootElement;

var commonFood = OpenFoodJson.DeserializeFood(File.ReadAllText(exp.GetProperty("common_food_fixture").GetString()!));
Check(commonFood.Name == exp.GetProperty("common_food_name").GetString(), "common/food.json name");
Check(commonFood.Identity.Gtin == exp.GetProperty("common_food_gtin").GetString(), "common/food.json gtin");

var offBarcode = exp.GetProperty("off_barcode").GetString()!;
var config = new ClientConfiguration(
    Resilience: new ResiliencePolicy(TimeSpan.FromSeconds(10), new RetryPolicy(0)),
    LogLevel: LogLevel.None
);

await using (var client = new OpenFoodClient(config))
{
    new OpenFoodFactsProvider(
        "OpenFood Compatibility/0.1 (contact@example.invalid)",
        new OpenFoodFactsEndpoints(new Uri($"{baseUrl}/off"), new Uri($"{baseUrl}/off"))
    ).Register(client);
    UsdaProvider.FromProxy(new Uri($"{baseUrl}/usda/fdc/v1")).Register(client);

    var offLookup = await client.GetByBarcodeAsync(offBarcode, new QueryOptions
    {
        Providers = ["off"],
        Profile = DataProfile.Nutrition,
    });
    var offFood = offLookup.Items.Single().Primary;
    Check(offFood.Identity.ProviderId == "off", "OFF provider id");
    Check(offFood.Name == exp.GetProperty("off_name").GetString(), "OFF product name");
    Check(offFood.Provenance.License == exp.GetProperty("off_license").GetString(), "OFF license");
    var set = offFood.Nutrition?.Per100g ?? throw new InvalidOperationException("missing OFF per100g");
    Check(set.Basis == NutritionBasis.StandardAmount, "OFF per100g basis");
    Check(set.Protein?.Value == exp.GetProperty("off_protein_g").GetDouble(), "OFF protein");
    Check(set.EnergyKcal?.Value == exp.GetProperty("off_energy_kcal").GetDouble(), "OFF energy kcal");
    Check(set.EnergyKj?.Value == exp.GetProperty("off_energy_kj").GetDouble(), "OFF energy kJ");

    var usdaLookup = await client.GetByIdAsync(
        "usda",
        exp.GetProperty("usda_id").GetString()!,
        new QueryOptions { Profile = DataProfile.Nutrition }
    );
    var usdaFood = usdaLookup.Items.Single().Primary;
    Check(usdaFood.Identity.ProviderId == "usda", "USDA provider id");
    Check(usdaFood.Name == exp.GetProperty("usda_name").GetString(), "USDA food name");
    Check(usdaFood.Provenance.License == exp.GetProperty("usda_license").GetString(), "USDA license");
    var usdaSet = usdaFood.Nutrition?.Per100g ?? throw new InvalidOperationException("missing USDA per100g");
    Check(usdaSet.Protein?.Value == exp.GetProperty("usda_protein_g").GetDouble(), "USDA protein");
    Check(usdaSet.Fat is null && usdaSet.EnergyKcal is null, "USDA missing fat/kcal");
    Check(usdaSet.EnergyAtwaterGeneral?.Value == exp.GetProperty("usda_energy_atwater_general").GetDouble(), "USDA Atwater general");
    Check(usdaSet.EnergyAtwaterSpecific?.Value == exp.GetProperty("usda_energy_atwater_specific").GetDouble(), "USDA Atwater specific");

    var batch = await client.GetBatchAsync("usda", [exp.GetProperty("usda_batch_id").GetString()!]);
    Check(batch.Items.Single().Outcome is BatchItemOutcome.Found(var found) && found.Name == exp.GetProperty("usda_batch_name").GetString(), "USDA batch name");

    using var page = await client.SearchAsync(exp.GetProperty("search_query").GetString()!, new QueryOptions { PageSize = 5 });
    Check(page.Result.Items.Count >= 2, "multi-provider search count");
    Check(page.Result.ProviderResults.All(r => r.Outcome is not ProviderOutcome.Failed), "multi-provider search errors");
}

foreach (var (prefix, expectedCode, expectedRetry) in new[]
{
    ("err-429", ErrorCode.RateLimit, (ulong?)5000),
    ("err-503", ErrorCode.ProviderUnavailable, (ulong?)null),
    ("err-parse", ErrorCode.Parse, (ulong?)null),
})
{
    await using var errClient = new OpenFoodClient(config);
    new OpenFoodFactsProvider(
        "OpenFood Compatibility/0.1 (contact@example.invalid)",
        new OpenFoodFactsEndpoints(new Uri($"{baseUrl}/{prefix}"), new Uri($"{baseUrl}/{prefix}"))
    ).Register(errClient);
    var res = await errClient.GetByBarcodeAsync(offBarcode);
    if (res.ProviderResults.Single().Outcome is not ProviderOutcome.Failed { Error: var failure })
        throw new InvalidOperationException($"expected Failed for {prefix}");
    Check(failure.Code == expectedCode, $"error code for {prefix}");
    Check(failure.Details?.RetryAfterMillis == expectedRetry, $"retryAfterMillis for {prefix}");
}

Console.WriteLine("PASS C#/.NET compatibility runner");
