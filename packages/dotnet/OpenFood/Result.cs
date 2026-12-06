using System.Text.Json.Serialization;

namespace OpenFood;

public sealed record FoodGroup
{
    [JsonConstructor]
    public FoodGroup(Food primary, IReadOnlyList<Food>? alternatives = null) =>
        (Primary, Alternatives) = (primary, alternatives ?? []);

    public Food Primary { get; }
    public IReadOnlyList<Food> Alternatives { get; }
}

[JsonPolymorphic(TypeDiscriminatorPropertyName = "status")]
[JsonDerivedType(typeof(ProviderOutcome.Success), "success")]
[JsonDerivedType(typeof(ProviderOutcome.Partial), "partial")]
[JsonDerivedType(typeof(ProviderOutcome.Failed), "failed")]
public abstract record ProviderOutcome
{
    private ProviderOutcome() { }
    public sealed record Success(uint RetrievedCount, ulong? TotalCount = null) : ProviderOutcome;
    public sealed record Partial(uint RetrievedCount, ulong? TotalCount, SdkError Error) : ProviderOutcome;
    public sealed record Failed(SdkError Error) : ProviderOutcome;
}

public sealed record ProviderResult(string ProviderId, ProviderOutcome Outcome);
public sealed record SearchResult(IReadOnlyList<FoodGroup> Items, IReadOnlyList<ProviderResult> ProviderResults,
    ulong? TotalCount, bool HasNextPage, bool IsPartial);
public sealed record LookupResult(IReadOnlyList<FoodGroup> Items, IReadOnlyList<ProviderResult> ProviderResults, bool IsPartial);

[JsonPolymorphic(TypeDiscriminatorPropertyName = "status")]
[JsonDerivedType(typeof(BatchItemOutcome.Found), "found")]
[JsonDerivedType(typeof(BatchItemOutcome.NotFound), "not_found")]
[JsonDerivedType(typeof(BatchItemOutcome.Failed), "failed")]
public abstract record BatchItemOutcome
{
    private BatchItemOutcome() { }
    public sealed record Found(Food Food) : BatchItemOutcome;
    public sealed record NotFound : BatchItemOutcome;
    public sealed record Failed(SdkError Error) : BatchItemOutcome;
}

public sealed record BatchItem(string ExternalId, BatchItemOutcome Outcome);
public sealed record BatchResult(string ProviderId, IReadOnlyList<BatchItem> Items, bool IsPartial);
