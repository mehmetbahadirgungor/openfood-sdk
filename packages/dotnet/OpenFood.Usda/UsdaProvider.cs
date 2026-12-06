using System.Diagnostics;
using System.Text.Json;

namespace OpenFood.Usda;

[DebuggerDisplay("UsdaProvider({mode})")]
public sealed class UsdaProvider
{
    private readonly string mode;
    [DebuggerBrowsable(DebuggerBrowsableState.Never)]
    private readonly JsonElement configuration;

    public UsdaProvider(string apiKey)
    {
        ArgumentNullException.ThrowIfNull(apiKey);
        mode = "api_key";
        configuration = JsonSerializer.SerializeToElement(new { access = mode, api_key = apiKey });
    }

    private UsdaProvider(Uri proxyBase)
    {
        ArgumentNullException.ThrowIfNull(proxyBase);
        mode = "proxy";
        configuration = JsonSerializer.SerializeToElement(new { access = mode, base_url = proxyBase.OriginalString });
    }

    public static UsdaProvider FromProxy(Uri proxyBase) => new(proxyBase);

    public void Register(OpenFoodClient client, ProviderPolicy? policy = null)
    {
        ArgumentNullException.ThrowIfNull(client);
        client.RegisterPackagedProvider("usda", "openfood_usda_native", configuration, policy);
    }

    public override string ToString() => $"UsdaProvider({mode})";
}
