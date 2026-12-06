using System.Text.Json;
using System.Text.Json.Serialization;

namespace OpenFood;

internal static class Wire
{
    internal static readonly JsonSerializerOptions Options = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        AllowOutOfOrderMetadataProperties = true,
        Converters = { new FoodTypeConverter(), new DurationConverter(),
            new JsonStringEnumConverter(JsonNamingPolicy.SnakeCaseLower, allowIntegerValues: false) },
    };

    internal static byte[] Encode<T>(T value) => JsonSerializer.SerializeToUtf8Bytes(value, Options);
    internal static T? Decode<T>(ReadOnlySpan<byte> value) => JsonSerializer.Deserialize<T>(value, Options);
    internal static JsonElement Element<T>(T value) => JsonSerializer.SerializeToElement(value, Options);

    internal static byte[] Input<T>(T value)
    {
        try { return Encode(value); }
        catch (Exception error) when (error is JsonException or ArgumentException or InvalidOperationException)
        {
            throw new OpenFoodException(ErrorCode.InvalidRequest);
        }
    }

    internal static T Required<T>(ReadOnlySpan<byte> value)
    {
        try { return Decode<T>(value) ?? throw new OpenFoodException(ErrorCode.Parse); }
        catch (JsonException) { throw new OpenFoodException(ErrorCode.Parse); }
    }

    internal static OpenFoodException Failure(NativeFailure failure)
    {
        try { return new OpenFoodException(Required<SdkError>(failure.Payload)); }
        catch (OpenFoodException error) { return error; }
    }
}
