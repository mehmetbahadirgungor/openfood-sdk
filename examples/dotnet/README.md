# C# / .NET Standalone Pantry Example

This example searches an application-owned `IFoodProvider` (`pantry`) using the
packaged `OpenFood` NuGet package.

## Build and run against a local NuGet feed

```sh
bash scripts/package/dotnet.sh /tmp/openfood-dotnet-dist
dotnet restore examples/dotnet/PantryExample.csproj --source /tmp/openfood-dotnet-dist
dotnet run --no-restore --project examples/dotnet/PantryExample.csproj
```

Expected output:

```text
Rolled oats (pantry)
```
