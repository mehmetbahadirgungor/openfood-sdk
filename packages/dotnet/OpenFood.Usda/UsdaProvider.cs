using System.Text.Json;

namespace OpenFood.Usda;

public sealed class UsdaProvider
{
    private readonly JsonElement configuration;

    public UsdaProvider(string apiKey)
    {
        ArgumentNullException.ThrowIfNull(apiKey);
        configuration = JsonSerializer.SerializeToElement(new { access = "api_key", api_key = apiKey });
    }

    private UsdaProvider(Uri proxyBase)
    {
        ArgumentNullException.ThrowIfNull(proxyBase);
        configuration = JsonSerializer.SerializeToElement(new { access = "proxy", base_url = proxyBase.OriginalString });
    }

    public static UsdaProvider FromProxy(Uri proxyBase) => new(proxyBase);

    public void Register(OpenFoodClient client, ProviderPolicy? policy = null)
    {
        ArgumentNullException.ThrowIfNull(client);
        client.RegisterPackagedProvider("usda", "openfood_usda_native", configuration, policy);
    }
}
