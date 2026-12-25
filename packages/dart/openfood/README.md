# OpenFood SDK for Dart and Flutter

The core package provides typed food records, per-source nutrition, async
search and lookup, and an independent provider registry for each client.
Implement `FoodProvider` to register an application-owned provider. Its
capabilities control query routing. A provider's cancellation signal also
completes when its attempt finishes successfully.

```bash
dart pub add openfood openfood_off openfood_usda
```

```dart
import 'package:openfood/openfood.dart';
import 'package:openfood_off/openfood_off.dart';

Future<void> main() async {
  final client = await OpenFoodClient.create(
    providers: [
      await OpenFoodFactsProvider.fromPackage(
        userAgent: 'MyApp/1.0 (me@example.com)',
      ),
    ],
  );
  try {
    final result = await client.getByBarcode(
      '3017620422003',
      options: QueryOptions(profile: DataProfile.nutrition),
    );
    for (final group in result.items) {
      final energy = group.primary.nutrition?.per100g?.energyKcal;
      print('${group.primary.name}: ${energy?.value} kcal per 100 g');
    }
  } finally {
    await client.close();
  }
}
```

The default profile returns identity, name, brands and provenance, so `nutrition`
is empty unless you request it. Select the nutrition profile as shown to include it.

Searches are paged. Call `nextPage()` on a `SearchResult` to fetch more records.
Pass a `CancellationToken` from `client.cancellationToken()` to a query to
cancel it independently of the client. A search continuation uses the token
passed to the original search. Inspect `providerResults` on search and lookup
results for source-specific errors and counts. Unsigned 64-bit counts and
source indexes use `BigInt` to preserve precision on native and browser Dart.

Set `ClientConfig.ranker` and choose `RankingStrategy.custom` to score pages.
The callback receives projected food records and their provider priorities.
Return one signed 64-bit `BigInt` score per candidate in request order. The
SDK sorts higher scores first, preserves the order of ties, and still groups
matching records using the shared Rust rules. Observe the ranking request's
cancellation signal when awaiting work.

## Supported platforms

Dart 3.10 or Flutter 3.38 and later bundle the right native library with your app.
There is no native setup.

| Platform | Architectures |
| --- | --- |
| Android 7 (API 24) and later | ARM64, x64 |
| iOS 16 and later | ARM64 devices, ARM64 and x64 simulators |
| macOS 13 and later | ARM64, x64 |
| Linux with glibc 2.34 and later | ARM64, x64 |
| Windows | ARM64, x64 |
| Web | See [Browser setup](#browser-setup) |

- **32-bit Android is not supported.** A Flutter APK also includes 32-bit ARM code by
  default. The SDK fails to load on such devices, so leave them out of your release with
  `flutter build apk --target-platform android-arm64,android-x64`.
- **Network access** follows the usual Flutter rules. Add the `INTERNET` permission to
  the main `AndroidManifest.xml`, and the `com.apple.security.network.client`
  entitlement on macOS.
- **Command-line programs** are compiled with `dart build cli`. Dart does not support
  `dart compile exe` for packages that bundle native libraries. Deploy the whole
  `bundle` directory it creates.
- **On macOS,** `dart run` and `dart build` need the Xcode command-line tools.

Pass `nativeLibraryPath` to load a library from another location.

## Browser setup

The package's `web` directory contains the compiled WebAssembly module and
`openfood_bootstrap.mjs`. Copy the directory's contents into your app's static
files, import the bootstrap module and await its `ready` promise before starting
the Dart or Flutter app. Call `OpenFoodClient.create()` without a native library
path.

For installed providers, place each selected package's Web assets in the same
directory as the core bootstrap. Import its module and await `ready` before
registering its Dart provider descriptor. Each provider is loaded separately.

## Development

From the repository root, `bash scripts/test/dart-native.sh` builds and tests the
native binding, `bash scripts/test/dart-packages.sh` tests packaged archives, and
`bash scripts/test/dart-browser.sh` runs the browser checks. See
[platform support](https://github.com/mehmetbahadirgungor/openfood-sdk/blob/main/docs/platform-support.md)
for the verified platforms.
