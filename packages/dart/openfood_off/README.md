# Open Food Facts for Dart and Flutter

```bash
dart pub add openfood openfood_off
```

Works in Flutter apps and Dart programs without native setup. See the
[supported platforms](https://pub.dev/packages/openfood#supported-platforms).

Register `OpenFoodFactsProvider` with an OpenFood client on a native target.
Identify your application with its name, version, and a contact address or URL.

```dart
import 'package:openfood/openfood.dart';
import 'package:openfood_off/openfood_off.dart';

final provider = await OpenFoodFactsProvider.fromPackage(
  userAgent: 'ExamplePantry/1.0 (pantry@example.invalid)',
);
await client.registerProvider(provider);
final result = await client.search(
  'rolled oats',
  options: QueryOptions(profile: DataProfile.nutrition),
);
```

The default profile returns identity, name, brands and provenance, so `nutrition`
is empty unless you request it. Select the nutrition profile as shown to include it.

The default endpoints are Product Opener and Search-a-licious. To use
compatible endpoints, pass both `productBase` and `searchBase` as HTTPS URIs.
The provider uses the client's shared HTTP transport and quotas. Use
`OpenFoodFactsProvider(libraryPath: ..., userAgent: ...)` when you deploy the
trusted native library at an explicit path.

On Web, stage the package's Web assets alongside the core assets and await
the `ready` promise exported by `openfood_off_bootstrap.mjs`. Register
`OpenFoodFactsProvider.forWeb()` with the same client. The browser controls the
User-Agent, and endpoints must allow the application's origin through CORS.

Open Food Facts data is distributed under the Open Database License (ODbL),
and hosted images may carry separate licenses such as CC BY-SA. Preserve
source attribution and license metadata in consumer applications. See the
[Open Food Facts terms of use](https://world.openfoodfacts.org/terms-of-use).
