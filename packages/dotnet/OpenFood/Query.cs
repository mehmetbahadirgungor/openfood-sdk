namespace OpenFood;

public enum DataProfile { Basic, Nutrition, Product, Full, Custom }
public enum FoodField { Brands, Description, Manufacturer, FoodType, Categories, Tags, Nutrition, Servings,
    Ingredients, Allergens, Additives, Media, Packaging, Localization }
public enum RankingStrategy { Default, ProviderPriority, Relevance, DataCompleteness, Custom, None }
public enum LanguageFallback { Original, None }
public enum FallbackTrigger { Network, Timeout, RateLimit, ProviderUnavailable, Authentication, UnsupportedOperation, Parse }

public sealed record FallbackConfig(bool Enabled = false, IReadOnlyList<string>? Providers = null,
    IReadOnlyCollection<FallbackTrigger>? Triggers = null, uint? MaxAttempts = null);

public sealed record SearchFilters(string? Brand = null, string? Category = null, string? Country = null);

/// <summary>An omitted value inherits the applicable provider or client option.</summary>
public sealed record QueryOptions
{
    public IReadOnlyList<string>? Providers { get; init; }
    public DataProfile? Profile { get; init; }
    public IReadOnlyCollection<FoodField>? Fields { get; init; }
    public IReadOnlyCollection<string>? Nutrients { get; init; }
    public bool? IncludeExtensions { get; init; }
    public bool? IncludeRawData { get; init; }
    public uint? PageSize { get; init; }
    public string? Language { get; init; }
    public LanguageFallback? LanguageFallback { get; init; }
    public IReadOnlyList<string>? FallbackLanguages { get; init; }
    public string? Country { get; init; }
    public SearchFilters? Filters { get; init; }
    public RankingStrategy? Ranking { get; init; }
    public IReadOnlyDictionary<string, int>? ProviderPriorities { get; init; }
    public bool? Deduplicate { get; init; }
    public bool? BypassCache { get; init; }
    public FallbackConfig? Fallback { get; init; }
}
