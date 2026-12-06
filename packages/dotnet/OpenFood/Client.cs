using System.Text.Json;

namespace OpenFood;

public enum ClientLifecycle { Created, Active, Closing, Closed }

/// <summary>The application-owned OpenFood registry and asynchronous client.</summary>
public sealed class OpenFoodClient : IAsyncDisposable
{
    private readonly ClientHandle handle;
    private readonly object shutdownGate = new();
    private Task? shutdown;

    public OpenFoodClient(ClientConfiguration? configuration = null, FoodRanker? ranker = null)
    {
        try
        {
            handle = NativeBridge.Create(configuration is null ? [] : Wire.Input(configuration),
                ranker is null ? null : Callback.Ranker(ranker));
        }
        catch (NativeFailure failure) { throw Wire.Failure(failure); }
    }

    public OpenFoodClient(ClientConfiguration? configuration, IEnumerable<IFoodProvider> providers, FoodRanker? ranker = null)
        : this(configuration, ranker)
    {
        ArgumentNullException.ThrowIfNull(providers);
        var registered = new List<string>();
        try
        {
            foreach (var provider in providers)
            {
                Register(provider);
                registered.Add(provider.Id);
            }
        }
        catch
        {
            for (var i = registered.Count - 1; i >= 0; i--)
            {
                try { RemoveProvider(registered[i]); } catch { }
            }
            handle.Dispose();
            throw;
        }
    }

    public ClientLifecycle Lifecycle
    {
        get
        {
            var current = Volatile.Read(ref shutdown);
            if (current is not null) return current.IsCompleted ? ClientLifecycle.Closed : ClientLifecycle.Closing;
            try { return Wire.Required<ClientLifecycle>(Command(new { operation = "lifecycle" })); }
            catch (OpenFoodException error) when (error.Code == ErrorCode.ClientClosed)
            {
                return Volatile.Read(ref shutdown)?.IsCompleted == true ? ClientLifecycle.Closed : ClientLifecycle.Closing;
            }
        }
    }

    public void Register(IFoodProvider provider, ProviderPolicy? policy = null)
    {
        ArgumentNullException.ThrowIfNull(provider);
        ArgumentNullException.ThrowIfNull(provider.Id);
        ArgumentNullException.ThrowIfNull(provider.Capabilities);
        var limits = provider.Limits;
        Command(new
        {
            operation = "register_host", provider.Id, provider.Capabilities,
            policy = new { enabled = policy?.Enabled, priority = policy?.Priority, defaults = policy?.Defaults,
                cacheTtl = policy?.CacheTtl, resilience = policy?.Resilience, limits.MaxCacheTtl, limits.Quota },
        }, Callback.Provider(provider));
    }

    /// <summary>Registers an installed native provider library explicitly trusted by the application.</summary>
    public void RegisterNativeProvider(string id, string absoluteLibraryPath, JsonElement configuration, ProviderPolicy? policy = null)
    {
        ArgumentNullException.ThrowIfNull(id);
        ArgumentNullException.ThrowIfNull(absoluteLibraryPath);
        Command(new { operation = "register_native", id, path = absoluteLibraryPath, configuration, policy });
    }

    /// <summary>Registers a trusted provider shipped as a native asset of an installed NuGet package.</summary>
    public void RegisterPackagedProvider(string id, string libraryName, JsonElement configuration, ProviderPolicy? policy = null)
    {
        ArgumentNullException.ThrowIfNull(id);
        ArgumentNullException.ThrowIfNull(libraryName);
        RegisterNativeProvider(id, PackagedProviderLibrary.Resolve(libraryName), configuration, policy);
    }

    public void RemoveProvider(string id)
    {
        ArgumentNullException.ThrowIfNull(id);
        Command(new { operation = "remove", id });
    }

    public void EnableProvider(string id)
    {
        ArgumentNullException.ThrowIfNull(id);
        Command(new { operation = "enable", id });
    }

    public void DisableProvider(string id)
    {
        ArgumentNullException.ThrowIfNull(id);
        Command(new { operation = "disable", id });
    }

    public void SetProviderPriority(string id, int priority)
    {
        ArgumentNullException.ThrowIfNull(id);
        Command(new { operation = "priority", id, priority });
    }

    public void ClearCache() => Command(new { operation = "clear_cache" });

    public IReadOnlyList<ProviderInfo> Providers() => Wire.Required<ProviderInfo[]>(Command(new { operation = "providers" }));

    public ProviderInfo? GetProvider(string id)
    {
        ArgumentNullException.ThrowIfNull(id);
        try { return Wire.Decode<ProviderInfo>(Command(new { operation = "provider", id })); }
        catch (JsonException) { throw new OpenFoodException(ErrorCode.Parse); }
    }

    public async Task<SearchPage> SearchAsync(string query, QueryOptions? options = null, CancellationToken cancellation = default)
    {
        ArgumentNullException.ThrowIfNull(query);
        var outcome = await Request(new { operation = "search", query, options }, cancellation).ConfigureAwait(false);
        return SearchPage.Create(outcome) ?? throw new OpenFoodException(ErrorCode.Parse);
    }

    public async Task<LookupResult> GetByBarcodeAsync(string barcode, QueryOptions? options = null, CancellationToken cancellation = default)
    {
        ArgumentNullException.ThrowIfNull(barcode);
        var outcome = await Request(new { operation = "barcode", barcode, options }, cancellation).ConfigureAwait(false);
        return Wire.Required<LookupResult>(outcome.Bytes);
    }

    public async Task<LookupResult> GetByIdAsync(string providerId, string externalId, QueryOptions? options = null,
        CancellationToken cancellation = default)
    {
        ArgumentNullException.ThrowIfNull(providerId);
        ArgumentNullException.ThrowIfNull(externalId);
        var outcome = await Request(new { operation = "id", providerId, externalId, options }, cancellation).ConfigureAwait(false);
        return Wire.Required<LookupResult>(outcome.Bytes);
    }

    public async Task<BatchResult> GetBatchAsync(string providerId, IReadOnlyList<string> externalIds, QueryOptions? options = null,
        CancellationToken cancellation = default)
    {
        ArgumentNullException.ThrowIfNull(providerId);
        ArgumentNullException.ThrowIfNull(externalIds);
        var outcome = await Request(new { operation = "batch", providerId, externalIds, options }, cancellation).ConfigureAwait(false);
        return Wire.Required<BatchResult>(outcome.Bytes);
    }

    public Task CloseAsync()
    {
        lock (shutdownGate) return shutdown ??= Shutdown();
    }

    public ValueTask DisposeAsync() => new(CloseAsync());

    private async Task Shutdown()
    {
        try { await NativeBridge.Start(handle, """{"operation":"shutdown"}"""u8, CancellationToken.None).ConfigureAwait(false); }
        catch (NativeFailure failure) { throw Wire.Failure(failure); }
        finally { handle.Dispose(); }
    }

    private void EnsureOpen()
    {
        if (Volatile.Read(ref shutdown) is not null) throw new OpenFoodException(ErrorCode.ClientClosed);
    }

    private byte[] Command<T>(T command, PacketCallback? callback = null)
    {
        EnsureOpen();
        try { return NativeBridge.Command(handle, Wire.Input(command), callback); }
        catch (NativeFailure failure) { throw Wire.Failure(failure); }
        catch (ObjectDisposedException) { throw new OpenFoodException(ErrorCode.ClientClosed); }
    }

    private async Task<NativeCompletion> Request<T>(T request, CancellationToken cancellation)
    {
        EnsureOpen();
        try { return await NativeBridge.Start(handle, Wire.Input(request), cancellation).ConfigureAwait(false); }
        catch (NativeFailure failure)
        {
            var error = Wire.Failure(failure);
            if (error.Code == ErrorCode.Cancelled) cancellation.ThrowIfCancellationRequested();
            throw error;
        }
        catch (ObjectDisposedException) { throw new OpenFoodException(ErrorCode.ClientClosed); }
    }
}

/// <summary>A result page and its continuation on the originating client.</summary>
public sealed class SearchPage : IDisposable
{
    private readonly PageHandle? native;
    private int disposed;

    private SearchPage(SearchResult result, PageHandle? native) => (Result, this.native) = (result, native);
    public SearchResult Result { get; }

    internal static SearchPage? Create(NativeCompletion outcome)
    {
        try
        {
            var result = Wire.Decode<SearchResult>(outcome.Bytes);
            if ((result?.HasNextPage ?? false) != (outcome.Page is not null))
                throw new OpenFoodException(ErrorCode.Parse);
            return result is null ? null : new SearchPage(result, outcome.Page);
        }
        catch (Exception error)
        {
            outcome.Page?.Dispose();
            if (error is JsonException) throw new OpenFoodException(ErrorCode.Parse);
            throw;
        }
    }

    public async Task<SearchPage?> NextPageAsync(CancellationToken cancellation = default)
    {
        if (Volatile.Read(ref disposed) != 0) throw new OpenFoodException(ErrorCode.ClientClosed);
        if (native is null) return null;
        try { return Create(await NativeBridge.Next(native, cancellation).ConfigureAwait(false)); }
        catch (NativeFailure failure)
        {
            var error = Wire.Failure(failure);
            if (error.Code == ErrorCode.Cancelled) cancellation.ThrowIfCancellationRequested();
            throw error;
        }
        catch (ObjectDisposedException) { throw new OpenFoodException(ErrorCode.ClientClosed); }
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref disposed, 1) == 0) native?.Dispose();
    }
}

public static class FoodUtilities
{
    public static Food Normalize(Food food)
    {
        ArgumentNullException.ThrowIfNull(food);
        return Utility<Food>(new { operation = "normalize", food });
    }

    public static double Convert(double amount, Unit source, Unit target)
    {
        ArgumentNullException.ThrowIfNull(source);
        ArgumentNullException.ThrowIfNull(target);
        return Utility<double>(new { operation = "convert", amount, source, target });
    }

    public static NutritionSet CalculateNutrition(Nutrition nutrition, double amount, Unit unit)
    {
        ArgumentNullException.ThrowIfNull(nutrition);
        ArgumentNullException.ThrowIfNull(unit);
        return Utility<NutritionSet>(new { operation = "calculate", nutrition, amount, unit });
    }

    private static T Utility<T>(object request)
    {
        try { return Wire.Required<T>(NativeBridge.Utility(Wire.Input(request))); }
        catch (NativeFailure failure) { throw Wire.Failure(failure); }
    }
}
