using System.Text.Json;

namespace OpenFood.Off;

public sealed record OpenFoodFactsEndpoints(Uri ProductBase, Uri SearchBase);

/// <summary>Supply an application name, version and contact address or URL as the user agent.</summary>
public sealed class OpenFoodFactsProvider(string userAgent, OpenFoodFactsEndpoints? endpoints = null)
{
    public void Register(OpenFoodClient client, ProviderPolicy? policy = null)
    {
        ArgumentNullException.ThrowIfNull(client);
        var configuration = JsonSerializer.SerializeToElement(new
        {
            user_agent = userAgent,
            endpoints = endpoints is null ? null : new
            {
                product_base = endpoints.ProductBase.OriginalString,
                search_base = endpoints.SearchBase.OriginalString,
            },
        });
        client.RegisterPackagedProvider("off", "openfood_off_native", configuration, policy);
    }
}
