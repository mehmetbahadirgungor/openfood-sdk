using OpenFood;
#if OFF
using OpenFood.Off;
#endif
#if USDA
using OpenFood.Usda;
#endif

await using var client = new OpenFoodClient(new ClientConfiguration(LogLevel: LogLevel.None));
var endpoint = new Uri("https://127.0.0.1:9");
var installed = new List<string>();
#if OFF
new OpenFoodFactsProvider("OpenFood .NET fixture/0.1 (contact@example.invalid)", new(endpoint, endpoint)).Register(client);
installed.Add("off");
#endif
#if USDA
string fixture = "synthetic_fixture_token";
var usda = new UsdaProvider(fixture);
if (usda.ToString()!.Contains(fixture) || usda.ToString() != "UsdaProvider(api_key)")
    throw new InvalidOperationException("USDA key exposed or unexpected ToString");
UsdaProvider.FromProxy(new Uri(endpoint, "/fdc/v1")).Register(client, new ProviderPolicy(Priority: 5));
if (client.GetProvider("usda")?.Priority != 5) throw new InvalidOperationException("Provider policy was not applied");
installed.Add("usda");
#endif

if (installed.Count == 0 || !client.Providers().Select(provider => provider.Id).Order().SequenceEqual(installed.Order()))
    throw new InvalidOperationException("Unexpected set of registered NuGet providers");
foreach (var id in installed)
{
    var result = await client.GetByIdAsync(id, "fixture.invalid").WaitAsync(TimeSpan.FromSeconds(5));
    if (result.ProviderResults.Single().Outcome is not ProviderOutcome.Failed { Error.Code: ErrorCode.InvalidRequest })
        throw new InvalidOperationException("Native NuGet provider did not return the expected typed failure");
}
Console.WriteLine($"PASS installed NuGet providers {string.Join(",", installed)}");
