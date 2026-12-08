using System.Text.Json;
using OpenFood;

static void Check(bool condition, string description)
{
    if (!condition) throw new InvalidOperationException(description);
}

var food = Wire.Decode<Food>(File.ReadAllBytes(args.Single())) ?? throw new InvalidOperationException("Missing food fixture");
Check(food.Gtin == "00036000291452" && food.Identity.ExternalId == "000123", "Shared food identity");
Check(food.Provenance.RetrievedAt == "2026-01-02T03:04:05.125Z" && food.Provenance.License == "CC0-1.0", "Provenance");
Check(food.FoodType == FoodType.Branded && food.Localization?.Variants?["fr"].Name == "Boisson à l’avoine", "Food fields");
Check(food.RawData?.Contains("0.00") == true && food.Extensions?["fixture"]["source_grade"].GetString() == "example", "Raw and extension data");
Check(!food.ToString().Contains("upstream") && !food.ToString().Contains("source_grade"), "Food inspection redaction");
var sets = food.Nutrition?.Sets ?? throw new InvalidOperationException("Missing nutrition fixture");
Check(sets.Count == 3 && sets[0].Unit == Unit.Gram && sets[1].Unit == Unit.Milliliter, "Distinct nutrition bases");
Check(food.Nutrition.Per100g?.Unit == Unit.Gram && food.Nutrition.Per100g.Calcium?.Value == 8, "Nutrition Per100g helper and Calcium property");
Check(food.Nutrition.Per100ml?.Unit == Unit.Milliliter && food.Nutrition.Per100ml.Protein?.Value == 51.248178375505404, "Nutrition Per100ml helper");
Check(food.Nutrition.PerServing?.ServingId == "glass" && food.Nutrition.Serving("glass")?.Basis == NutritionBasis.Serving, "Nutrition PerServing and Serving helper");
Check(food.Nutrition.Serving("missing") is null, "Nutrition missing serving");
var preferredNutrition = new Nutrition([
    new NutritionSet(new Dictionary<string, NutrientAmount> { ["protein"] = new(1, Unit.Gram) }) { Amount = 100, Unit = Unit.Gram, Basis = NutritionBasis.StandardAmount },
    new NutritionSet(new Dictionary<string, NutrientAmount> { ["protein"] = new(2, Unit.Gram) }) { Amount = 100, Unit = Unit.Gram, Basis = NutritionBasis.StandardAmount, ProviderRecommended = true },
]);
Check(preferredNutrition.Per100g?.Protein?.Value == 2, "ProviderRecommended precedence");
Check(sets[0][StandardNutrient.Protein]?.Value == 0 && sets[0].Protein?.Value == 0 && sets[0][StandardNutrient.Sodium] is null, "Reported zero and missing nutrient");
Check(sets[2]["fixture:unmapped"]?.Unit == Unit.InternationalUnit && sets[2].Preparation == PreparationState.Unknown,
    "Custom nutrient and default preparation");
Check(Wire.Decode<FoodType>("\"future_food\""u8) == FoodType.Unknown, "Unknown food type");
Check(Wire.Decode<Food>(Wire.Encode(food))?.RawData == food.RawData, "Food round trip");
Check(new Unit("\uFEFFg").Code == "\uFEFFg" && new Unit("é") != new Unit("e\u0301"), "Exact custom unit text");

var dynamicSet = Wire.Decode<NutritionSet>("""
    {"source":{"index":18446744073709551615},"preparation":{"other":"roasted"},"nutrients":{"salt":null,
     "vitamin_b12":{"value":1.5,"unit":"µg","qualifier":{"other":"trace"}},"energy_kcal":{"value":10,"unit":"kcal"}}}
    """u8) ?? throw new InvalidOperationException("Missing dynamic nutrition set");
Check(dynamicSet.Source?.Index == ulong.MaxValue && dynamicSet.Basis == NutritionBasis.Unknown, "Exact unsigned source index and default basis");
Check(dynamicSet.Preparation == PreparationState.Other("roasted") && !dynamicSet.Nutrients.ContainsKey("salt"), "Tagged source label and null nutrient");
Check(dynamicSet[StandardNutrient.VitaminB12]?.Qualifier == NutrientQualifier.Other("trace")
    && dynamicSet[StandardNutrient.EnergyKcal]?.Value == 10, "Typed registry lookup");
Check(Wire.Decode<NutritionSet>(Wire.Encode(dynamicSet))?.Source?.Index == ulong.MaxValue, "Exact counter round trip");

using (var query = JsonDocument.Parse(Wire.Encode(new QueryOptions
{
    Fields = [FoodField.FoodType], IncludeRawData = false, FallbackLanguages = [],
    ProviderPriorities = new Dictionary<string, int> { ["source_name"] = int.MinValue },
})))
{
    Check(query.RootElement.GetProperty("fields")[0].GetString() == "food_type" &&
        !query.RootElement.TryGetProperty("profile", out _) && query.RootElement.GetProperty("fallback_languages").GetArrayLength() == 0 &&
        query.RootElement.GetProperty("provider_priorities").GetProperty("source_name").GetInt32() == int.MinValue, "Query overrides");
}

var search = Wire.Decode<SearchResult>("""
    {"items":[],"provider_results":[{"provider_id":"fixture","outcome":{"retrieved_count":1,"status":"partial",
     "total_count":18446744073709551615,"error":{"code":"rate_limit","details":{"http_status":429,
     "retry_after_millis":18446744073709551615}}}}],"total_count":18446744073709551615,"has_next_page":true,"is_partial":true}
    """u8);
Check(search is { TotalCount: ulong.MaxValue, HasNextPage: true, IsPartial: true } &&
    search.ProviderResults[0].Outcome is ProviderOutcome.Partial { Error: { Code: ErrorCode.RateLimit,
        Details: { HttpStatus: 429, RetryAfterMillis: ulong.MaxValue } } }, "Typed partial result and structured errors");
var batch = new BatchItem("fixture", new BatchItemOutcome.Failed(new SdkError(ErrorCode.Parse)));
Check(Wire.Decode<BatchItem>(Wire.Encode(batch)) == batch, "Typed batch failure round trip");

// Public OpenFoodJson, unknown enum fallback, negative nutrient & non-string converter errors, FallbackConfig, exception message.
var publicRoundTrip = OpenFoodJson.DeserializeFood(OpenFoodJson.SerializeFood(food));
Check(publicRoundTrip.RawData == food.RawData && publicRoundTrip.Gtin == food.Gtin, "OpenFoodJson Food round trip");
var unknownEnumSet = OpenFoodJson.Deserialize<NutritionSet>("""{"basis":"future_basis","nutrients":{"protein":{"value":-0.0,"unit":"g","kind":"future_kind"}}}""");
Check(unknownEnumSet.Basis == NutritionBasis.Unknown && unknownEnumSet.Protein?.Kind == NutrientValueKind.Unknown, "Unknown NutritionBasis/NutrientValueKind fallback");
Check(BitConverter.DoubleToInt64Bits(unknownEnumSet.Protein!.Value) == BitConverter.DoubleToInt64Bits(0.0), "-0.0 normalized");
foreach (var badJson in new[] {
    """{"value":-1,"unit":"g"}""",
    """{"value":1,"unit":123}""",
})
{
    try { _ = OpenFoodJson.Deserialize<NutrientAmount>(badJson); throw new InvalidOperationException($"Invalid JSON accepted: {badJson}"); }
    catch (JsonException) { }
}
try { _ = OpenFoodJson.Deserialize<FoodType>("123"); throw new InvalidOperationException("Non-string FoodType accepted"); }
catch (JsonException) { }
try { _ = new NutrientAmount(-1, Unit.Gram); throw new InvalidOperationException("Negative NutrientAmount accepted"); }
catch (ArgumentOutOfRangeException) { }
var validAmount = new NutrientAmount(1, Unit.Gram);
try { _ = validAmount with { Value = -1 }; throw new InvalidOperationException("Negative NutrientAmount with-init accepted"); }
catch (ArgumentOutOfRangeException) { }
try { _ = new NutritionSet(new Dictionary<string, NutrientAmount>()) { Amount = -1 }; throw new InvalidOperationException("Negative NutritionSet.Amount accepted"); }
catch (ArgumentOutOfRangeException) { }
try { _ = new NutritionSet(new Dictionary<string, NutrientAmount>()) { Amount = double.NaN }; throw new InvalidOperationException("NaN NutritionSet.Amount accepted"); }
catch (ArgumentOutOfRangeException) { }
try { _ = new Serving("bad", 0, Unit.Gram); throw new InvalidOperationException("Zero Serving.Amount accepted"); }
catch (ArgumentOutOfRangeException) { }
try { _ = new Serving("ok", 10, Unit.Gram) with { WeightG = -1 }; throw new InvalidOperationException("Negative Serving.WeightG accepted"); }
catch (ArgumentOutOfRangeException) { }
var serving = new Serving("portion", 2, Unit.Gram, 40, 30, "Small portion");
var (servingId, servingAmount, servingUnit, servingWeight, servingVolume, servingDescription) = serving;
Check(servingId == "portion" && servingAmount == 2 && servingUnit == Unit.Gram &&
    servingWeight == 40 && servingVolume == 30 && servingDescription == "Small portion", "Public Serving deconstruction");
try { _ = OpenFoodJson.Deserialize<Serving>("""{"id":"bad","amount":0,"unit":"g"}"""); throw new InvalidOperationException("Zero JSON Serving accepted"); }
catch (JsonException) { }
var fallbackQuery = new QueryOptions
{
    Fallback = new FallbackConfig(Enabled: true, Providers: ["usda"], Triggers: [FallbackTrigger.Timeout, FallbackTrigger.ProviderUnavailable], MaxAttempts: 2),
};
var decodedFallback = OpenFoodJson.Deserialize<QueryOptions>(OpenFoodJson.Serialize(fallbackQuery));
Check(decodedFallback.Fallback?.Enabled == true && decodedFallback.Fallback.Providers!.SequenceEqual(["usda"]), "FallbackConfig round trip");
Check(new OpenFoodException(ErrorCode.InvalidRequest, new ErrorDetails(InvalidRequest: InvalidRequestReason.EmptyQuery)).Message.Contains("EmptyQuery"), "Exception message preserves reason");

// Exercise all 22 StandardNutrient properties, configuration policies, and model structures.
var allNutrientMap = new Dictionary<string, NutrientAmount>
{
    ["energy_kcal"] = new(100, Unit.Kilocalorie),
    ["energy_kj"] = new(418, Unit.Kilojoule),
    ["energy_atwater_general"] = new(99, Unit.Kilocalorie),
    ["energy_atwater_specific"] = new(101, Unit.Kilocalorie),
    ["protein"] = new(5, Unit.Gram),
    ["fat"] = new(2, Unit.Gram),
    ["saturated_fat"] = new(0.5, Unit.Gram),
    ["cholesterol"] = new(0, Unit.Milligram),
    ["carbohydrates"] = new(15, Unit.Gram),
    ["carbohydrate_by_difference"] = new(14, Unit.Gram),
    ["sugars"] = new(1, Unit.Gram),
    ["fiber"] = new(3, Unit.Gram),
    ["salt"] = new(0.1, Unit.Gram),
    ["sodium"] = new(40, Unit.Milligram),
    ["alcohol"] = new(0, Unit.Gram),
    ["calcium"] = new(20, Unit.Milligram),
    ["iron"] = new(1.2, Unit.Milligram),
    ["magnesium"] = new(30, Unit.Milligram),
    ["phosphorus"] = new(80, Unit.Milligram),
    ["potassium"] = new(90, Unit.Milligram),
    ["vitamin_b12"] = new(0.4, Unit.Microgram),
    ["vitamin_c"] = new(2, Unit.Milligram),
};
var fullSet = new NutritionSet(allNutrientMap) { Amount = 100, Unit = Unit.Gram, Basis = NutritionBasis.StandardAmount };
Check(new NutrientAmount?[]
{
    fullSet.EnergyKcal, fullSet.EnergyKj, fullSet.EnergyAtwaterGeneral, fullSet.EnergyAtwaterSpecific,
    fullSet.Protein, fullSet.Fat, fullSet.SaturatedFat, fullSet.Cholesterol,
    fullSet.Carbohydrates, fullSet.CarbohydrateByDifference, fullSet.Sugars, fullSet.Fiber,
    fullSet.Salt, fullSet.Sodium, fullSet.Alcohol, fullSet.Calcium,
    fullSet.Iron, fullSet.Magnesium, fullSet.Phosphorus, fullSet.Potassium,
    fullSet.VitaminB12, fullSet.VitaminC,
}.All(x => x is not null), "All 22 NutritionSet helpers");

var fullFood = new Food(new FoodIdentity("pantry", "oats", "0036000291452"), "Rolled oats", new Provenance("2026-01-01T00:00:00Z"))
{
    Servings = [new Serving("bowl", 50, Unit.Gram, WeightG: 50, VolumeMl: null, Description: "One bowl")],
    Ingredients = new Ingredients("Oats", ["oats"]),
    Allergens = new Allergens(["gluten"], []),
    Media = [new FoodImage("https://example.invalid/oats.jpg", Role: "front", Language: "en", License: "CC-BY-SA-4.0")],
    Packaging = [new Packaging(Shape: "bag", Material: "paper", Quantity: "500 g")],
    Localization = new Localization("en", new Dictionary<string, LocalizedFood> { ["en"] = new("Rolled oats", "Plain oats", "Oats") }),
};
Check(OpenFoodJson.DeserializeFood(OpenFoodJson.SerializeFood(fullFood)).Servings?[0].Description == "One bowl", "Full Food structures");
var config = new ClientConfiguration(
    Defaults: new QueryOptions
    {
        Profile = DataProfile.Product,
        Providers = ["pantry"],
        Nutrients = ["protein"],
        IncludeExtensions = true,
        PageSize = 10,
        Language = "en",
        LanguageFallback = LanguageFallback.None,
        Country = "us",
        Filters = new SearchFilters("Acme", "grains", "us"),
        Ranking = RankingStrategy.Relevance,
        Deduplicate = true,
        BypassCache = false,
    },
    MaxConcurrentProviders: 4,
    Cache: new CachePolicy(Enabled: true, MaxEntries: 64, Ttl: TimeSpan.FromSeconds(30)),
    Resilience: new ResiliencePolicy(
        Timeout: TimeSpan.FromSeconds(2),
        Retry: new RetryPolicy(2, TimeSpan.FromMilliseconds(50), TimeSpan.FromSeconds(1)),
        CircuitBreaker: new CircuitBreakerPolicy(3, TimeSpan.FromSeconds(10)),
        RateLimit: new RequestQuota(10, TimeSpan.FromSeconds(1))),
    LogLevel: LogLevel.Warning);
var serializedCfg = OpenFoodJson.Serialize(config);
Check(serializedCfg.Contains("\"secs\":30") && new ProviderPolicy(Priority: 2).Priority == 2, "Configuration serialization");
Check(new HostProviderLimits(TimeSpan.FromSeconds(60), new RequestQuota(5, TimeSpan.FromSeconds(1))).Quota?.MaxAttempts == 5, "HostProviderLimits");
Console.WriteLine("PASS OpenFood C# common models");
