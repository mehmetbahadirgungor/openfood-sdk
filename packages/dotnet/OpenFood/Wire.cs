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
        Converters = { new FoodTypeConverter(), new JsonStringEnumConverter(JsonNamingPolicy.SnakeCaseLower, allowIntegerValues: false) },
    };

    internal static byte[] Encode<T>(T value) => JsonSerializer.SerializeToUtf8Bytes(value, Options);
    internal static T? Decode<T>(ReadOnlySpan<byte> value) => JsonSerializer.Deserialize<T>(value, Options);
    internal static JsonElement Element<T>(T value) => JsonSerializer.SerializeToElement(value, Options);
}
