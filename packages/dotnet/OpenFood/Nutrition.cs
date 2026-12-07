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
        if (reader.TokenType != JsonTokenType.String)
            throw new JsonException("Invalid OpenFood unit code");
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

[JsonConverter(typeof(NutritionBasisConverter))]
public enum NutritionBasis { StandardAmount, Serving, Custom, Unknown }

[JsonConverter(typeof(NutrientValueKindConverter))]
public enum NutrientValueKind { Reported, SourceComputed, Estimated, SdkCalculated, Unknown }

internal sealed class NutritionBasisConverter : JsonConverter<NutritionBasis>
{
    public override NutritionBasis Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        if (reader.TokenType != JsonTokenType.String)
            throw new JsonException("Invalid OpenFood nutrition basis");
        return reader.GetString() switch
        {
            "standard_amount" => NutritionBasis.StandardAmount,
            "serving" => NutritionBasis.Serving,
            "custom" => NutritionBasis.Custom,
            _ => NutritionBasis.Unknown,
        };
    }

    public override void Write(Utf8JsonWriter writer, NutritionBasis value, JsonSerializerOptions options) =>
        writer.WriteStringValue(JsonNamingPolicy.SnakeCaseLower.ConvertName(value.ToString()));
}

internal sealed class NutrientValueKindConverter : JsonConverter<NutrientValueKind>
{
    public override NutrientValueKind Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        if (reader.TokenType != JsonTokenType.String)
            throw new JsonException("Invalid OpenFood nutrient value kind");
        return reader.GetString() switch
        {
            "reported" => NutrientValueKind.Reported,
            "source_computed" => NutrientValueKind.SourceComputed,
            "estimated" => NutrientValueKind.Estimated,
            "sdk_calculated" => NutrientValueKind.SdkCalculated,
            _ => NutrientValueKind.Unknown,
        };
    }

    public override void Write(Utf8JsonWriter writer, NutrientValueKind value, JsonSerializerOptions options) =>
        writer.WriteStringValue(JsonNamingPolicy.SnakeCaseLower.ConvertName(value.ToString()));
}

internal sealed class NonNegativeDoubleConverter : JsonConverter<double>
{
    public override double Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        if (reader.TokenType != JsonTokenType.Number || !reader.TryGetDouble(out var value) || !double.IsFinite(value) || value < 0.0)
            throw new JsonException("OpenFood numeric value must be finite and nonnegative");
        return value == 0.0 ? 0.0 : value;
    }

    public override void Write(Utf8JsonWriter writer, double value, JsonSerializerOptions options)
    {
        if (!double.IsFinite(value) || value < 0.0)
            throw new JsonException("OpenFood numeric value must be finite and nonnegative");
        writer.WriteNumberValue(value == 0.0 ? 0.0 : value);
    }
}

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

public sealed record NutrientAmount
{
    private readonly double value;
    private readonly Unit unit = null!;

    [JsonConstructor]
    public NutrientAmount(double Value, Unit Unit, NutrientValueKind Kind = NutrientValueKind.Unknown,
        NutrientValueKind? OriginalKind = null, NutritionSource? Source = null, NutrientQualifier? Qualifier = null)
    {
        this.Value = Value;
        this.Unit = Unit;
        this.Kind = Kind;
        this.OriginalKind = OriginalKind;
        this.Source = Source;
        this.Qualifier = Qualifier;
    }

    [JsonConverter(typeof(NonNegativeDoubleConverter))]
    public double Value
    {
        get => value;
        init
        {
            if (!double.IsFinite(value) || value < 0.0)
                throw new ArgumentOutOfRangeException(nameof(Value), "OpenFood nutrient value must be finite and nonnegative");
            this.value = value == 0.0 ? 0.0 : value;
        }
    }

    public Unit Unit
    {
        get => unit;
        init
        {
            ArgumentNullException.ThrowIfNull(value, nameof(Unit));
            unit = value;
        }
    }
    public NutrientValueKind Kind { get; init; }
    public NutrientValueKind? OriginalKind { get; init; }
    public NutritionSource? Source { get; init; }
    public NutrientQualifier? Qualifier { get; init; }
}

public sealed record NutritionSet([property: JsonConverter(typeof(NutrientMapConverter))] IReadOnlyDictionary<string, NutrientAmount> Nutrients)
{
    private readonly double? amount;

    [JsonConverter(typeof(NonNegativeDoubleConverter))]
    public double? Amount
    {
        get => amount;
        init
        {
            if (value is double number)
            {
                if (!double.IsFinite(number) || number < 0.0)
                    throw new ArgumentOutOfRangeException(nameof(Amount), "OpenFood nutrition reference amount must be finite and nonnegative");
                amount = number == 0.0 ? 0.0 : number;
            }
            else
            {
                amount = null;
            }
        }
    }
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

    [JsonIgnore] public NutrientAmount? EnergyKcal => this[StandardNutrient.EnergyKcal];
    [JsonIgnore] public NutrientAmount? EnergyKj => this[StandardNutrient.EnergyKj];
    [JsonIgnore] public NutrientAmount? EnergyAtwaterGeneral => this[StandardNutrient.EnergyAtwaterGeneral];
    [JsonIgnore] public NutrientAmount? EnergyAtwaterSpecific => this[StandardNutrient.EnergyAtwaterSpecific];
    [JsonIgnore] public NutrientAmount? Protein => this[StandardNutrient.Protein];
    [JsonIgnore] public NutrientAmount? Fat => this[StandardNutrient.Fat];
    [JsonIgnore] public NutrientAmount? SaturatedFat => this[StandardNutrient.SaturatedFat];
    [JsonIgnore] public NutrientAmount? Cholesterol => this[StandardNutrient.Cholesterol];
    [JsonIgnore] public NutrientAmount? Carbohydrates => this[StandardNutrient.Carbohydrates];
    [JsonIgnore] public NutrientAmount? CarbohydrateByDifference => this[StandardNutrient.CarbohydrateByDifference];
    [JsonIgnore] public NutrientAmount? Sugars => this[StandardNutrient.Sugars];
    [JsonIgnore] public NutrientAmount? Fiber => this[StandardNutrient.Fiber];
    [JsonIgnore] public NutrientAmount? Salt => this[StandardNutrient.Salt];
    [JsonIgnore] public NutrientAmount? Sodium => this[StandardNutrient.Sodium];
    [JsonIgnore] public NutrientAmount? Alcohol => this[StandardNutrient.Alcohol];
    [JsonIgnore] public NutrientAmount? Calcium => this[StandardNutrient.Calcium];
    [JsonIgnore] public NutrientAmount? Iron => this[StandardNutrient.Iron];
    [JsonIgnore] public NutrientAmount? Magnesium => this[StandardNutrient.Magnesium];
    [JsonIgnore] public NutrientAmount? Phosphorus => this[StandardNutrient.Phosphorus];
    [JsonIgnore] public NutrientAmount? Potassium => this[StandardNutrient.Potassium];
    [JsonIgnore] public NutrientAmount? VitaminB12 => this[StandardNutrient.VitaminB12];
    [JsonIgnore] public NutrientAmount? VitaminC => this[StandardNutrient.VitaminC];
}

public sealed record Nutrition(IReadOnlyList<NutritionSet> Sets)
{
    [JsonIgnore]
    public NutritionSet? Per100g =>
        Preferred(set => set.Basis == NutritionBasis.StandardAmount && set.Amount == 100.0 && set.Unit == Unit.Gram);

    [JsonIgnore]
    public NutritionSet? Per100ml =>
        Preferred(set => set.Basis == NutritionBasis.StandardAmount && set.Amount == 100.0 && set.Unit == Unit.Milliliter);

    [JsonIgnore]
    public NutritionSet? PerServing => Preferred(set => set.Basis == NutritionBasis.Serving);

    public NutritionSet? Serving(string id)
    {
        ArgumentNullException.ThrowIfNull(id);
        return Preferred(set => set.Basis == NutritionBasis.Serving && set.ServingId == id);
    }

    private NutritionSet? Preferred(Func<NutritionSet, bool> matches)
    {
        NutritionSet? first = null;
        foreach (var set in Sets)
        {
            if (!matches(set)) continue;
            if (set.ProviderRecommended) return set;
            first ??= set;
        }
        return first;
    }
}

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
