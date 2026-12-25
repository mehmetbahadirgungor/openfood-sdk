# USDA FoodData Central for Dart and Flutter

```bash
dart pub add openfood openfood_usda
```

Works in Flutter apps and Dart programs without native setup. See the
[supported platforms](https://pub.dev/packages/openfood#supported-platforms).

Register `UsdaProvider` with an OpenFood client on a native target. Read your
FoodData Central API key from local configuration.

```dart
import 'package:openfood/openfood.dart';
import 'package:openfood_usda/openfood_usda.dart';

final provider = await UsdaProvider.fromPackage(
  apiKey: localApiKey,
);
await client.registerProvider(provider);
final result = await client.getById(
  '171077',
  provider: 'usda',
  options: QueryOptions(profile: DataProfile.nutrition),
);
```

Use `UsdaProvider.proxyFromPackage` with an HTTPS `baseUrl` for a compatible,
consumer-operated FoodData Central v1 endpoint. The proxy supplies its own
upstream credentials. The `UsdaProvider` and `UsdaProvider.withProxy`
constructors also accept an explicit path to a trusted native library.

On Web, stage the package's Web assets alongside the core assets and await
the `ready` promise exported by `openfood_usda_bootstrap.mjs`. Register
`UsdaProvider.proxyForWeb(baseUrl: ...)` with a compatible HTTPS endpoint.
Configure that endpoint to allow the application's origin through CORS and
keep its upstream credentials on the server.

FoodData Central data is available under CC0 1.0. Retain source attribution
and respect API quotas. See the
[FoodData Central API guide](https://fdc.nal.usda.gov/api-guide/).
