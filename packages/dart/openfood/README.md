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

See the [implementation ledger](../../../IMPLEMENTATION_STATUS.md) for verified
platforms and remaining distribution gates.
