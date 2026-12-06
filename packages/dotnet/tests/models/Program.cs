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
Check(sets[0][StandardNutrient.Protein]?.Value == 0 && sets[0][StandardNutrient.Sodium] is null, "Reported zero and missing nutrient");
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
Console.WriteLine("PASS OpenFood C# common models");
