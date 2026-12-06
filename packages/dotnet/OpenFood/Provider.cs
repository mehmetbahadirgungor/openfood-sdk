namespace OpenFood;

public sealed record FilterCapabilities(bool Brand = false, bool Category = false, bool Country = false);
public sealed record LocalizationCapabilities(bool Language = false, bool Country = false);
public sealed record ProviderRestrictions(bool AllowCaching = false, bool AllowRawData = false, bool AllowExtensions = false);

public sealed record ProviderCapabilities
{
    public bool TextSearch { get; init; }
    public bool BarcodeLookup { get; init; }
    public bool IdLookup { get; init; }
    public bool BatchLookup { get; init; }
    public bool Pagination { get; init; }
    public bool UpstreamFieldSelection { get; init; }
    public FilterCapabilities Filters { get; init; } = new();
    public LocalizationCapabilities Localization { get; init; } = new();
    public uint? MaxPageSize { get; init; }
    public uint? MaxBatchSize { get; init; }
    public ProviderRestrictions Restrictions { get; init; } = new();
}

public enum ProviderStatus { Unknown, Available, Unavailable, RateLimited }
public sealed record ProviderInfo(string Id, bool Enabled, int Priority, ProviderCapabilities Capabilities, ProviderStatus Status);
public sealed record FoodProjection(DataProfile Profile, IReadOnlyList<FoodField>? Fields, IReadOnlyList<string>? Nutrients,
    bool IncludeExtensions, bool IncludeRawData);
public sealed record ProviderContext(FoodProjection Projection, string? Language, string? Country,
    LanguageFallback LanguageFallback, IReadOnlyList<string> FallbackLanguages, CancellationToken Cancellation);
public sealed record ProviderSearchRequest(string Query, uint PageSize, string? Cursor, SearchFilters Filters);
public sealed record ProviderSearchPage(IReadOnlyList<Food> Foods, ulong? TotalCount = null, string? NextCursor = null, SdkError? PartialError = null);
public sealed record ProviderBarcodeResult(IReadOnlyList<Food> Foods, SdkError? PartialError = null);

/// <summary>Implement the operations declared in the provider capabilities. SDK callbacks may run concurrently.</summary>
public interface IFoodProvider
{
    string Id { get; }
    ProviderCapabilities Capabilities { get; }
    HostProviderLimits Limits => new();

    Task<ProviderSearchPage> SearchAsync(ProviderSearchRequest request, ProviderContext context) => Unsupported<ProviderSearchPage>();
    Task<ProviderBarcodeResult> GetByBarcodeAsync(string gtin, ProviderContext context) => Unsupported<ProviderBarcodeResult>();
    Task<Food?> GetByIdAsync(string externalId, ProviderContext context) => Unsupported<Food?>();
    Task<IReadOnlyList<BatchItem>> GetBatchAsync(IReadOnlyList<string> externalIds, ProviderContext context) => Unsupported<IReadOnlyList<BatchItem>>();

    private static Task<T> Unsupported<T>() => Task.FromException<T>(new OpenFoodException(ErrorCode.UnsupportedOperation));
}

public sealed record RankingCandidate(Food Food, int Priority);

/// <summary>Return one score per candidate in the same order. Higher scores rank first.</summary>
public delegate Task<IReadOnlyList<long>> FoodRanker(IReadOnlyList<RankingCandidate> candidates, string query, CancellationToken cancellation);
