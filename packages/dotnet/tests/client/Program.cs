using System.Text.Json;
using System.Text.Json.Serialization;
using OpenFood;

static void Check(bool condition, string criterion)
{
    if (!condition) throw new InvalidOperationException(criterion);
}

var options = new JsonSerializerOptions { PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower };
options.Converters.Add(new JsonStringEnumConverter(JsonNamingPolicy.SnakeCaseLower));
var fixture = JsonSerializer.Deserialize<Food>(File.ReadAllText(args.Single()), options)
    ?? throw new InvalidOperationException("Missing common food fixture");
Check(FoodUtilities.Normalize(fixture).Provenance == fixture.Provenance, "Rust normalization");
Check(FoodUtilities.Convert(2, Unit.Kilogram, Unit.Gram) == 2000, "Rust measurement conversion");
try { _ = FoodUtilities.Convert(1, Unit.Liter, Unit.Gram); throw new InvalidOperationException("Incompatible units converted"); }
catch (OpenFoodException error) when (error.Code == ErrorCode.UnsupportedOperation) { }
try
{
    _ = new OpenFoodClient(new ClientConfiguration(Cache: new CachePolicy(Ttl: TimeSpan.FromSeconds(-1))));
    throw new InvalidOperationException("Invalid duration was accepted");
}
catch (OpenFoodException error) when (error.Code == ErrorCode.InvalidRequest) { }
var derived = FoodUtilities.CalculateNutrition(fixture.Nutrition!, 200, Unit.Gram);
Check(derived[StandardNutrient.Protein]?.Value == 0 && derived[StandardNutrient.Sodium] is null
    && derived[StandardNutrient.Calcium]?.Value == 16, "Rust nutrition calculation and missing values");

var trace = new NutrientAmount(0, Unit.Microgram, Qualifier: NutrientQualifier.Other("trace"));
var limit = new NutrientAmount(0.5, Unit.Microgram, Qualifier: NutrientQualifier.LessThanOrEqual);
var reported = new NutritionSet(new Dictionary<string, NutrientAmount> { ["vitamin_b12"] = trace, ["fixture:limit"] = limit })
{
    Basis = NutritionBasis.StandardAmount,
    Amount = 100,
    Unit = Unit.Gram,
    Preparation = PreparationState.Other("roasted"),
    Source = new NutritionSource("Fixture panel", ulong.MaxValue),
};
var normalized = FoodUtilities.Normalize(fixture with { Nutrition = new Nutrition([reported]) });
var normalizedSet = normalized.Nutrition!.Sets.Single();
Check(normalizedSet.Preparation == reported.Preparation && normalizedSet.Source == reported.Source
    && normalizedSet[StandardNutrient.VitaminB12] == trace && normalizedSet["fixture:limit"] == limit,
    "Host-created source labels, qualifiers and exact indices survive Rust normalization");

using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(18));
var pantry = new Pantry(fixture);
await using var client = new OpenFoodClient(new ClientConfiguration(
    Defaults: new QueryOptions { Profile = DataProfile.Nutrition, FallbackLanguages = ["en"] },
    Cache: new CachePolicy(true, 8, TimeSpan.FromSeconds(45)),
    Resilience: new ResiliencePolicy(TimeSpan.FromSeconds(2), new RetryPolicy(0)), LogLevel: LogLevel.None),
    (candidates, query, cancellation) =>
    {
        Check(query == "rank" && !cancellation.IsCancellationRequested, "Typed C# ranking context");
        return Task.FromResult<IReadOnlyList<long>>(candidates.Select(item =>
            item.Food.Identity.ExternalId == "preferred" ? long.MaxValue : long.MinValue).ToArray());
    });
Check(client.Lifecycle == ClientLifecycle.Created, "Created lifecycle");
client.Register(pantry, new ProviderPolicy(Priority: -3));
Check(client.GetProvider("pantry")?.Priority == -3, "Provider policy");
Check(client.GetProvider("missing") is null, "Unknown provider inspection");
try { client.Register(pantry); throw new InvalidOperationException("Duplicate provider registered"); }
catch (OpenFoodException error) when (error.Details?.InvalidRequest == InvalidRequestReason.DuplicateProvider) { }
client.DisableProvider("pantry");
Check(!client.Providers()[0].Enabled, "Provider disablement");
client.EnableProvider("pantry");
client.SetProviderPriority("pantry", int.MinValue);
Check(client.GetProvider("pantry")?.Priority == int.MinValue, "Exact provider priority");

var queryOptions = new QueryOptions { IncludeRawData = true, PageSize = 1, Filters = new SearchFilters("Example"), Deduplicate = false };
var initial = await client.SearchAsync("pages", queryOptions, deadline.Token);
using (initial)
{
    Check(initial.Result is { HasNextPage: true, TotalCount: ulong.MaxValue }, "Exact page count");
    var first = initial.Result.Items[0].Primary;
    Check(first.Nutrition?.Sets[0][StandardNutrient.Protein]?.Value == 0 && first.RawData is null, "Typed nutrition and provider restriction");
    using var next = await initial.NextPageAsync(deadline.Token) ?? throw new InvalidOperationException("Missing second page");
    Check(next.Result.Items[0].Primary.Identity.ExternalId == "second" && await next.NextPageAsync(deadline.Token) is null,
        "Opaque cursor and exhaustion");
}
try { await initial.NextPageAsync(deadline.Token); throw new InvalidOperationException("Disposed page was usable"); }
catch (OpenFoodException error) when (error.Code == ErrorCode.ClientClosed) { }

using (var ranked = await client.SearchAsync("rank", new QueryOptions { Ranking = RankingStrategy.Custom }, deadline.Token))
    Check(ranked.Result.Items.Select(item => item.Primary.Identity.ExternalId).SequenceEqual(["preferred", "ordinary"]), "Signed custom ranker scores");
using (var partial = await client.SearchAsync("partial", cancellation: deadline.Token))
    Check(partial.Result.IsPartial && partial.Result.ProviderResults[0].Outcome is ProviderOutcome.Partial, "Partial provider result");
using (var failed = await client.SearchAsync("private", cancellation: deadline.Token))
    Check(failed.Result.ProviderResults[0].Outcome is ProviderOutcome.Failed { Error.Code: ErrorCode.Parse }, "Sanitized provider error");
using (var failed = await client.SearchAsync("typed failure", cancellation: deadline.Token))
    Check(failed.Result.ProviderResults[0].Outcome is ProviderOutcome.Failed
        { Error: { Code: ErrorCode.UnsupportedOperation, Details.HttpStatus: 418 } }, "Typed host failure details");

Check((await client.GetByBarcodeAsync("036000291452", cancellation: deadline.Token)).Items[0].Primary.Gtin == fixture.Gtin,
    "Canonical barcode callback");
Check((await client.GetByIdAsync("pantry", "missing", cancellation: deadline.Token)).Items.Count == 0, "Missing ID");
string[] ids = ["one", "missing", "bad", "one"];
var batch = await client.GetBatchAsync("pantry", ids, cancellation: deadline.Token);
Check(batch.IsPartial && batch.Items.Select(item => item.ExternalId).SequenceEqual(ids) &&
    batch.Items[1].Outcome is BatchItemOutcome.NotFound && batch.Items[2].Outcome is BatchItemOutcome.Failed, "Ordered batch outcomes");

int calls = pantry.Searches;
(await client.SearchAsync("cache", cancellation: deadline.Token)).Dispose();
(await client.SearchAsync("cache", cancellation: deadline.Token)).Dispose();
Check(pantry.Searches == calls + 1, "Cache hit");
client.ClearCache();
(await client.SearchAsync("cache", cancellation: deadline.Token)).Dispose();
Check(pantry.Searches == calls + 2, "Cache invalidation");

using (var token = CancellationTokenSource.CreateLinkedTokenSource(deadline.Token))
{
    var pending = client.SearchAsync("hold", cancellation: token.Token);
    await pantry.Entered.Task.WaitAsync(deadline.Token);
    client.RemoveProvider("pantry");
    await token.CancelAsync();
    try { using var page = await pending; throw new InvalidOperationException("Cancelled request completed"); }
    catch (OperationCanceledException error) { Check(error.CancellationToken == token.Token, "Caller cancellation token"); }
    await pantry.Stopped.Task.WaitAsync(deadline.Token);
}

var replacement = new Pantry(fixture);
client.Register(replacement);

using (var token = CancellationTokenSource.CreateLinkedTokenSource(deadline.Token))
{
    var pending = client.SearchAsync("hold-throw", cancellation: token.Token);
    await replacement.Entered.Task.WaitAsync(deadline.Token);
    await token.CancelAsync();
    try { using var page = await pending; throw new InvalidOperationException("Cancelled request completed"); }
    catch (OperationCanceledException error) { Check(error.CancellationToken == token.Token, "Throwing cancellation callback preserved cancellation"); }
    await replacement.Stopped.Task.WaitAsync(deadline.Token);
}

var held = new Pantry(fixture);
client.RemoveProvider("pantry");
client.Register(held);
var closing = client.SearchAsync("hold", cancellation: deadline.Token);
await held.Entered.Task.WaitAsync(deadline.Token);
await client.CloseAsync();
try { using var page = await closing; throw new InvalidOperationException("Closing request completed"); }
catch (OpenFoodException error) when (error.Code == ErrorCode.Cancelled) { }
await held.Stopped.Task.WaitAsync(deadline.Token);
Check(client.Lifecycle == ClientLifecycle.Closed, "Closed lifecycle");
try { using var page = await client.SearchAsync("closed"); throw new InvalidOperationException("Closed client admitted work"); }
catch (OpenFoodException error) when (error.Code == ErrorCode.ClientClosed) { }

// Null guards, constructor providers convenience + rollback, FR-028 fallback, client rate-limit inheritance, public OpenFoodJson.
Check(OpenFoodJson.DeserializeFood(OpenFoodJson.SerializeFood(fixture)).Identity == fixture.Identity, "Public OpenFoodJson round trip");
try { _ = new OpenFoodClient(null, [new Pantry(fixture), new Pantry(fixture)]); throw new InvalidOperationException("Duplicate constructor providers accepted"); }
catch (OpenFoodException error) when (error.Code == ErrorCode.InvalidRequest && error.Details?.InvalidRequest == InvalidRequestReason.DuplicateProvider) { }
await using var fallbackClient = new OpenFoodClient(
    new ClientConfiguration(Resilience: new ResiliencePolicy(Retry: new RetryPolicy(0), RateLimit: new RequestQuota(1, TimeSpan.FromSeconds(60)))),
    [new FailingPrimary(fixture), new Pantry(fixture)]);
try { _ = await fallbackClient.SearchAsync(null!); throw new InvalidOperationException("Null query accepted"); }
catch (ArgumentNullException) { }
var fallbackLookup = await fallbackClient.GetByBarcodeAsync("036000291452", new QueryOptions
{
    Providers = ["primary"],
    Fallback = new FallbackConfig(Enabled: true, Providers: ["pantry"], Triggers: [FallbackTrigger.ProviderUnavailable], MaxAttempts: 1),
}, deadline.Token);
Check(fallbackLookup.Items.Single().Primary.Identity.ProviderId == "pantry", "C# FR-028 sequential fallback");
var rateLimited = await fallbackClient.GetByIdAsync("primary", "x", cancellation: deadline.Token);
Check(rateLimited.ProviderResults.Single().Outcome is ProviderOutcome.Failed { Error.Code: ErrorCode.RateLimit }, "C# inherited client rateLimit");

Console.WriteLine("PASS OpenFood typed C# client and custom provider");

sealed class Pantry(Food fixture) : IFoodProvider
{
    private int searches;
    public int Searches => Volatile.Read(ref searches);
    public string Id => "pantry";
    public ProviderCapabilities Capabilities => new()
    {
        TextSearch = true, BarcodeLookup = true, IdLookup = true, BatchLookup = true, Pagination = true,
        Filters = new(Brand: true), Localization = new(Language: true), Restrictions = new(AllowCaching: true),
    };
    public HostProviderLimits Limits => new(MaxCacheTtl: TimeSpan.FromSeconds(30));
    public TaskCompletionSource Entered { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
    public TaskCompletionSource Stopped { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);

    public async Task<ProviderSearchPage> SearchAsync(ProviderSearchRequest request, ProviderContext context)
    {
        Interlocked.Increment(ref searches);
        switch (request.Query)
        {
            case "hold":
                Entered.SetResult();
                try { await Task.Delay(Timeout.Infinite, context.Cancellation); }
                finally { Stopped.SetResult(); }
                return new([]);
            case "hold-throw":
                using (context.Cancellation.Register(() => throw new InvalidOperationException("cancel hook boom")))
                {
                    Entered.SetResult();
                    try { await Task.Delay(Timeout.Infinite, context.Cancellation); }
                    finally { Stopped.SetResult(); }
                }
                return new([]);
            case "private": throw new InvalidOperationException("private upstream text");
            case "typed failure": throw new OpenFoodException(ErrorCode.UnsupportedOperation, new ErrorDetails(HttpStatus: 418));
            case "rank": return new([Item("ordinary"), Item("preferred")]);
            case "partial": return new([Item("usable")], PartialError: new SdkError(ErrorCode.Timeout));
            case "pages":
                if (request.PageSize != 1 || request.Filters.Brand != "Example" || context.Projection.Profile != DataProfile.Nutrition
                    || !context.FallbackLanguages.SequenceEqual(["en"])) throw new InvalidOperationException("Unresolved options");
                return new([Item(request.Cursor ?? "first")], ulong.MaxValue, request.Cursor is null ? "second" : null);
            default: return new([Item("default")]);
        }
    }

    public Task<ProviderBarcodeResult> GetByBarcodeAsync(string gtin, ProviderContext context) =>
        Task.FromResult(new ProviderBarcodeResult([Item("barcode", gtin)]));

    public Task<Food?> GetByIdAsync(string id, ProviderContext context) => Task.FromResult(id == "missing" ? null : Item(id));

    public Task<IReadOnlyList<BatchItem>> GetBatchAsync(IReadOnlyList<string> ids, ProviderContext context) =>
        Task.FromResult<IReadOnlyList<BatchItem>>(ids.Select(id => new BatchItem(id, id switch
        {
            "missing" => new BatchItemOutcome.NotFound(),
            "bad" => new BatchItemOutcome.Failed(new(ErrorCode.Parse)),
            _ => new BatchItemOutcome.Found(Item(id)),
        })).ToArray());

    private Food Item(string id, string? gtin = null) => fixture with { Identity = new FoodIdentity(Id, id, gtin) };
}

sealed class FailingPrimary(Food fixture) : IFoodProvider
{
    public string Id => "primary";
    public ProviderCapabilities Capabilities => new() { BarcodeLookup = true, IdLookup = true };

    public Task<ProviderBarcodeResult> GetByBarcodeAsync(string gtin, ProviderContext context) =>
        Task.FromException<ProviderBarcodeResult>(new OpenFoodException(ErrorCode.ProviderUnavailable));

    public Task<Food?> GetByIdAsync(string externalId, ProviderContext context) =>
        Task.FromResult<Food?>(fixture with { Identity = new FoodIdentity(Id, externalId) });
}
