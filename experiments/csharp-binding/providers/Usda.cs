namespace OpenFood.Poc.Usda;

public static class UsdaProvider
{
    public static bool Register(Client client) =>
        client.RegisterAsync(20, (query, _) => Task.FromResult(query + 20));
}
