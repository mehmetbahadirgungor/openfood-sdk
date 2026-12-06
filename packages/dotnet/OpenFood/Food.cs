using System.Text.Json;
using System.Text.Json.Serialization;

namespace OpenFood;

public sealed record FoodIdentity(string ProviderId, string ExternalId, string? Gtin = null);

/// <summary>Source metadata. Timestamps retain their original fractional-second precision.</summary>
public sealed record Provenance(string RetrievedAt, string? SourceUrl = null, string? License = null, string? UpdatedAt = null);

[JsonConverter(typeof(FoodTypeConverter))]
public enum FoodType { Generic, Branded, Prepared, Restaurant, Supplement, Other, Unknown }

public sealed record Serving(string Id, double Amount, Unit Unit, double? WeightG = null,
    double? VolumeMl = null, string? Description = null);
public sealed record Ingredients(string? Text = null, IReadOnlyList<string>? Items = null);
public sealed record Allergens(IReadOnlyList<string>? Contains = null, IReadOnlyList<string>? Traces = null);
public sealed record FoodImage(string Url, string? Role = null, string? Language = null, string? License = null);
public sealed record Packaging(string? Shape = null, string? Material = null, string? Quantity = null);
public sealed record LocalizedFood(string? Name = null, string? Description = null, string? IngredientsText = null);
public sealed record Localization(string? Language = null, IReadOnlyDictionary<string, LocalizedFood>? Variants = null);

public sealed record Food(FoodIdentity Identity, string Name, Provenance Provenance)
{
    [JsonIgnore]
    public string? Gtin => Identity.Gtin;

    public IReadOnlyList<string>? Brands { get; init; }
    public string? Description { get; init; }
    public string? Manufacturer { get; init; }
    public FoodType? FoodType { get; init; }
    public IReadOnlyList<string>? Categories { get; init; }
    public IReadOnlyList<string>? Tags { get; init; }
    public Nutrition? Nutrition { get; init; }
    public IReadOnlyList<Serving>? Servings { get; init; }
    public Ingredients? Ingredients { get; init; }
    public Allergens? Allergens { get; init; }
    public IReadOnlyList<string>? Additives { get; init; }
    public IReadOnlyList<FoodImage>? Media { get; init; }
    public IReadOnlyList<Packaging>? Packaging { get; init; }
    public Localization? Localization { get; init; }
    public IReadOnlyDictionary<string, IReadOnlyDictionary<string, JsonElement>>? Extensions { get; init; }
    public string? RawData { get; init; }

    public override string ToString() => $"Food({Identity.ProviderId}, {Identity.ExternalId}, {Name})";
}

internal sealed class FoodTypeConverter : JsonConverter<FoodType>
{
    public override FoodType Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        if (reader.TokenType != JsonTokenType.String)
            throw new JsonException("Invalid OpenFood food type");
        return reader.GetString() switch
        {
            "generic" => FoodType.Generic,
            "branded" => FoodType.Branded,
            "prepared" => FoodType.Prepared,
            "restaurant" => FoodType.Restaurant,
            "supplement" => FoodType.Supplement,
            "other" => FoodType.Other,
            _ => FoodType.Unknown,
        };
    }

    public override void Write(Utf8JsonWriter writer, FoodType value, JsonSerializerOptions options) =>
        writer.WriteStringValue(value.ToString().ToLowerInvariant());
}
