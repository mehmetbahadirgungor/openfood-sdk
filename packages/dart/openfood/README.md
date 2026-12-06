# OpenFood SDK for Dart and Flutter

The core package provides typed food records, per-source nutrition, async
search and lookup, and an independent provider registry for each client.
Implement `FoodProvider` to register an application-owned provider. Its
capabilities control query routing. A provider's cancellation signal also
completes when its attempt finishes successfully.

## Run locally

From the repository root, build and verify the native binding with
`bash scripts/test/dart-native.sh`. This uses the installed Dart SDK and
requires cached Dart dependencies. `OpenFoodClient.create` accepts the absolute
path to the resulting shared library through `nativeLibraryPath`.

```dart
final client = await OpenFoodClient.create(
  nativeLibraryPath: libraryPath,
  providers: [pantryProvider],
);
try {
  final first = await client.search(
    'oats',
    options: QueryOptions(profile: DataProfile.nutrition),
  );
  for (final item in first.items) {
    print(item.primary.name);
  }
  final next = await first.nextPage();
  print(next?.items.length ?? 0);
} finally {
  await client.close();
}
```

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

## Prebuilt Linux packages

The Linux x86_64 archive places the core library in the package's ABI
directory. `OpenFoodClient.create()` finds it in an installed Dart package.
Install `openfood_off` and `openfood_usda` separately to add their providers.
For a standalone AOT executable, place the selected prebuilt libraries in
`lib/openfood/linux_x64/` next to the executable so it can find them at runtime.

Run `bash scripts/test/dart-packages.sh` to test local archives against a Dart
consumer with an isolated package cache and without Rust tools on its PATH.
The test requires Python with PyYAML and cached Dart runtime dependencies.

## Browser setup

Build the release bridge for `wasm32-unknown-unknown`, then generate browser
assets from `target/wasm32-unknown-unknown/release/openfood_dart_bridge.wasm`
with `wasm-bindgen` 0.2.130 and `--target web`. Copy the generated JavaScript and
WASM beside `web/openfood_bootstrap.mjs` in your app's static files. Import that
module and await its `ready` promise before starting the Dart or Flutter app.
Call `OpenFoodClient.create()` without a native library path in the app.

For installed providers, place each selected package's Web assets in the same
directory as the core bootstrap. Import its module and await `ready` before
registering its Dart provider descriptor. Each provider is loaded separately.

Run `bash scripts/test/dart-browser.sh` from the repository root to build the
assets and exercise them in Chromium against an offline Dart provider. The
test uses a content security policy that permits WebAssembly compilation and
limits scripts and network requests to the app's origin.
Use `bash scripts/test/dart-packages.sh --web` to verify installed archives
with both official providers. Set `FIREFOX_BIN` to enable the Firefox check.

See the [implementation ledger](https://github.com/mehmetbahadirgungor/openfood-sdk/blob/main/IMPLEMENTATION_STATUS.md)
for verified platforms and remaining distribution gates.
