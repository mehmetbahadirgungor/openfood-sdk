# USDA FoodData Central for Dart and Flutter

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
