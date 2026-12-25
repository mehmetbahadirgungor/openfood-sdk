import 'dart:async';

import 'package:openfood/openfood.dart';

/// Registers Dart callbacks and returns from `main` without calling `exit`.
///
/// Arguments: the native library path, and `close` or `leave-open`.
Future<void> main(List<String> arguments) async {
  final client = await OpenFoodClient.create(
    nativeLibraryPath: arguments[0],
    config: ClientConfig(
      defaults: QueryOptions(ranking: RankingStrategy.custom),
      ranker: (request) async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return request.candidates.map((_) => BigInt.one);
      },
    ),
    providers: [_SlowProvider()],
  );
  final result = await client.search('oats');
  if (arguments[1] == 'close') await client.close();
  print('found ${result.items.single.primary.name}');
}

class _SlowProvider extends FoodProvider {
  @override
  String get id => 'slow';

  @override
  ProviderCapabilities get capabilities =>
      const ProviderCapabilities(textSearch: true);

  @override
  Future<ProviderSearchPage> search(
    ProviderSearchRequest request,
    ProviderRequestOptions options,
  ) async {
    // Complete from a microtask-free timer so only pending work keeps the
    // isolate alive between the request and its response.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return ProviderSearchPage(
      foods: [
        Food(
          identity: FoodIdentity(providerId: id, externalId: 'oats'),
          name: 'Rolled oats',
          provenance: Provenance(retrievedAt: DateTime.utc(2026)),
        ),
      ],
    );
  }
}
