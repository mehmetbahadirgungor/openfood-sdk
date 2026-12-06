using System.Text.Json;

namespace OpenFood;

internal static class Callback
{
    internal static PacketCallback Provider(IFoodProvider provider) => (packet, cancellation) =>
        Map(async () =>
        {
            using var payload = JsonDocument.Parse(packet);
            var request = payload.RootElement;
            if (request.GetProperty("version").GetInt32() != 1) throw new OpenFoodException(ErrorCode.Parse);
            var call = request.GetProperty("call");
            var operation = call.GetProperty("operation").GetString();
            var context = Decode<ProviderOptions>(request.GetProperty("options")).WithCancellation(cancellation);
            object reply = operation switch
            {
                "search" => await Search(provider, call, context).ConfigureAwait(false),
                "barcode" => await Barcode(provider, call, context).ConfigureAwait(false),
                "id" => new { operation, food = await provider.GetByIdAsync(Decode<IdCall>(call).ExternalId, context).ConfigureAwait(false) },
                "batch" => new { operation, items = await provider.GetBatchAsync(Decode<BatchCall>(call).ExternalIds, context).ConfigureAwait(false) },
                _ => throw new OpenFoodException(ErrorCode.Parse),
            };
            return Wire.Encode(new { version = 1, outcome = new { status = "success", reply } });
        });

    internal static PacketCallback Ranker(FoodRanker ranker) => (packet, cancellation) => Map(async () =>
    {
        var request = Wire.Required<RankRequest>(packet);
        var scores = await ranker(request.Candidates, request.Query, cancellation).ConfigureAwait(false);
        return Wire.Encode(new { status = "success", scores });
    });

    private static async Task<object> Search(IFoodProvider provider, JsonElement call, ProviderContext context)
    {
        var result = await provider.SearchAsync(Decode<ProviderSearchRequest>(call), context).ConfigureAwait(false);
        return new { operation = "search", result.Foods, result.TotalCount, result.NextCursor, result.PartialError };
    }

    private static async Task<object> Barcode(IFoodProvider provider, JsonElement call, ProviderContext context)
    {
        var result = await provider.GetByBarcodeAsync(Decode<BarcodeCall>(call).Gtin, context).ConfigureAwait(false);
        return new { operation = "barcode", result.Foods, result.PartialError };
    }

    private static T Decode<T>(JsonElement element) => element.Deserialize<T>(Wire.Options)
        ?? throw new OpenFoodException(ErrorCode.Parse);

    private static async Task<byte[]> Map(Func<Task<byte[]>> operation)
    {
        try { return await operation().ConfigureAwait(false); }
        catch (OpenFoodException failure) { throw new NativeFailure(Wire.Encode(failure.Error)); }
    }

    private sealed record RankRequest(string Query, IReadOnlyList<RankingCandidate> Candidates);
    private sealed record BarcodeCall(string Gtin);
    private sealed record IdCall(string ExternalId);
    private sealed record BatchCall(IReadOnlyList<string> ExternalIds);

    private sealed record ProviderOptions(FoodProjection Projection, string? Language, string? Country,
        LanguageFallback LanguageFallback, IReadOnlyList<string> FallbackLanguages)
    {
        internal ProviderContext WithCancellation(CancellationToken cancellation) =>
            new(Projection, Language, Country, LanguageFallback, FallbackLanguages, cancellation);
    }
}
