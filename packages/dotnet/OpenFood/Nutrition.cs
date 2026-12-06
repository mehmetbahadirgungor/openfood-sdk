using System.Text.Json;
using System.Text.Json.Serialization;

namespace OpenFood;

[JsonConverter(typeof(UnitConverter))]
public sealed record Unit
{
    public string Code { get; }

    public Unit(string code)
    {
        ArgumentNullException.ThrowIfNull(code);
        if (code.Length == 0 || char.IsWhiteSpace(code[0]) || char.IsWhiteSpace(code[^1]) || code.Any(char.IsControl))
            throw new ArgumentException("Invalid OpenFood unit code", nameof(code));
        Code = code;
    }

    public static Unit Kilogram { get; } = new("kg");
    public static Unit Gram { get; } = new("g");
    public static Unit Milligram { get; } = new("mg");
    public static Unit Microgram { get; } = new("µg");
    public static Unit Liter { get; } = new("L");
    public static Unit Milliliter { get; } = new("mL");
    public static Unit Kilocalorie { get; } = new("kcal");
    public static Unit Kilojoule { get; } = new("kJ");
    public static Unit InternationalUnit { get; } = new("IU");

    public override string ToString() => Code;
}

internal sealed class UnitConverter : JsonConverter<Unit>
{
    public override Unit Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        try { return new Unit(reader.GetString() ?? throw new JsonException("Missing OpenFood unit code")); }
        catch (ArgumentException failure) { throw new JsonException("Invalid OpenFood unit code", failure); }
    }

    public override void Write(Utf8JsonWriter writer, Unit value, JsonSerializerOptions options) => writer.WriteStringValue(value.Code);
}

public enum StandardNutrient
{
    EnergyKcal, EnergyKj, EnergyAtwaterGeneral, EnergyAtwaterSpecific, Protein, Fat, SaturatedFat, Cholesterol,
    Carbohydrates, CarbohydrateByDifference, Sugars, Fiber, Salt, Sodium, Alcohol, Calcium, Iron, Magnesium,
    Phosphorus, Potassium, VitaminB12, VitaminC,
}

public enum NutritionBasis { StandardAmount, Serving, Custom, Unknown }
public enum NutrientValueKind { Reported, SourceComputed, Estimated, SdkCalculated, Unknown }

[JsonConverter(typeof(PreparationStateConverter))]
public sealed record PreparationState
{
    public enum State { AsSold, Prepared, Unknown, Other }

    private PreparationState(State kind, string? label = null) => (Kind, Label) = (kind, label);
    public State Kind { get; }
    public string? Label { get; }
    public static PreparationState AsSold { get; } = new(State.AsSold);
    public static PreparationState Prepared { get; } = new(State.Prepared);
    public static PreparationState Unknown { get; } = new(State.Unknown);
    public static PreparationState Other(string label) => new(State.Other, label ?? throw new ArgumentNullException(nameof(label)));
}

[JsonConverter(typeof(NutrientQualifierConverter))]
public sealed record NutrientQualifier
{
    public enum Relation { LessThan, LessThanOrEqual, GreaterThan, GreaterThanOrEqual, Approximate, Other }

    private NutrientQualifier(Relation kind, string? label = null) => (Kind, Label) = (kind, label);
    public Relation Kind { get; }
    public string? Label { get; }
    public static NutrientQualifier LessThan { get; } = new(Relation.LessThan);
    public static NutrientQualifier LessThanOrEqual { get; } = new(Relation.LessThanOrEqual);
    public static NutrientQualifier GreaterThan { get; } = new(Relation.GreaterThan);
    public static NutrientQualifier GreaterThanOrEqual { get; } = new(Relation.GreaterThanOrEqual);
    public static NutrientQualifier Approximate { get; } = new(Relation.Approximate);
    public static NutrientQualifier Other(string label) => new(Relation.Other, label ?? throw new ArgumentNullException(nameof(label)));
}

internal static class SourceLabel
{
    internal static string Read(ref Utf8JsonReader reader)
    {
        using var document = JsonDocument.ParseValue(ref reader);
        var label = document.RootElement;
        if (label.ValueKind != JsonValueKind.Object || !label.TryGetProperty("other", out var other)
            || other.ValueKind != JsonValueKind.String)
            throw new JsonException("Invalid OpenFood source label");
        return other.GetString()!;
    }

    internal static void Write(Utf8JsonWriter writer, string kind, string? label)
    {
        if (label is null)
        {
            writer.WriteStringValue(JsonNamingPolicy.SnakeCaseLower.ConvertName(kind));
            return;
        }
        writer.WriteStartObject();
        writer.WriteString("other", label);
        writer.WriteEndObject();
    }
}

internal sealed class PreparationStateConverter : JsonConverter<PreparationState>
{
    public override PreparationState Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options) =>
        reader.TokenType == JsonTokenType.String ? reader.GetString() switch
        {
            "as_sold" => PreparationState.AsSold,
            "prepared" => PreparationState.Prepared,
            "unknown" => PreparationState.Unknown,
            _ => throw new JsonException("Invalid OpenFood preparation state"),
        } : PreparationState.Other(SourceLabel.Read(ref reader));

    public override void Write(Utf8JsonWriter writer, PreparationState value, JsonSerializerOptions options) =>
        SourceLabel.Write(writer, value.Kind.ToString(), value.Label);
}

internal sealed class NutrientQualifierConverter : JsonConverter<NutrientQualifier>
{
    public override NutrientQualifier Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options) =>
        reader.TokenType == JsonTokenType.String ? reader.GetString() switch
        {
            "less_than" => NutrientQualifier.LessThan,
            "less_than_or_equal" => NutrientQualifier.LessThanOrEqual,
            "greater_than" => NutrientQualifier.GreaterThan,
            "greater_than_or_equal" => NutrientQualifier.GreaterThanOrEqual,
            "approximate" => NutrientQualifier.Approximate,
            _ => throw new JsonException("Invalid OpenFood nutrient qualifier"),
        } : NutrientQualifier.Other(SourceLabel.Read(ref reader));

    public override void Write(Utf8JsonWriter writer, NutrientQualifier value, JsonSerializerOptions options) =>
        SourceLabel.Write(writer, value.Kind.ToString(), value.Label);
}

public sealed record NutritionSource(string? Name = null, ulong? Index = null, string? Reference = null);

public sealed record NutrientAmount(double Value, Unit Unit, NutrientValueKind Kind = NutrientValueKind.Unknown,
    NutrientValueKind? OriginalKind = null, NutritionSource? Source = null, NutrientQualifier? Qualifier = null);

public sealed record NutritionSet([property: JsonConverter(typeof(NutrientMapConverter))] IReadOnlyDictionary<string, NutrientAmount> Nutrients)
{
    public double? Amount { get; init; }
    public Unit? Unit { get; init; }
    public NutritionBasis Basis { get; init; } = NutritionBasis.Unknown;
    public PreparationState Preparation { get; init; } = PreparationState.Unknown;
    public NutritionSource? Source { get; init; }
    public string? ServingId { get; init; }
    public bool ProviderRecommended { get; init; }

    public NutrientAmount? this[string id] => Nutrients.GetValueOrDefault(id);
    public NutrientAmount? this[StandardNutrient nutrient] => this[nutrient switch
    {
        StandardNutrient.VitaminB12 => "vitamin_b12",
        _ => JsonNamingPolicy.SnakeCaseLower.ConvertName(nutrient.ToString()),
    }];
}

public sealed record Nutrition(IReadOnlyList<NutritionSet> Sets);

internal sealed class NutrientMapConverter : JsonConverter<IReadOnlyDictionary<string, NutrientAmount>>
{
    public override IReadOnlyDictionary<string, NutrientAmount> Read(ref Utf8JsonReader reader, Type typeToConvert,
        JsonSerializerOptions options)
    {
        var nutrients = JsonSerializer.Deserialize<Dictionary<string, NutrientAmount?>>(ref reader, options)
            ?? throw new JsonException("Missing OpenFood nutrients");
        var present = new Dictionary<string, NutrientAmount>(StringComparer.Ordinal);
        foreach (var (id, value) in nutrients)
            if (value is not null) present.Add(id, value);
        return present;
    }

    public override void Write(Utf8JsonWriter writer, IReadOnlyDictionary<string, NutrientAmount> value,
        JsonSerializerOptions options) => JsonSerializer.Serialize(writer, value, options);
}
