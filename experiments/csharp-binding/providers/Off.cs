namespace OpenFood.Poc.Off;

public static class OffProvider
{
    public static bool Register(Client client) =>
        client.RegisterAsync(10, (query, _) => Task.FromResult(query + 10));
}
