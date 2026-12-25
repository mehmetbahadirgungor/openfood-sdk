import 'dart:io';

import 'package:openfood/openfood.dart';

/// An application-owned source. It runs offline and needs no API key.
///
/// To query live data, install `openfood_off` or `openfood_usda` and register
/// their providers in the same way.
class PantryProvider extends FoodProvider {
  @override
  String get id => 'pantry';

  @override
  ProviderCapabilities get capabilities =>
      const ProviderCapabilities(textSearch: true);

  static final _foods = [
    Food(
      identity: FoodIdentity(providerId: 'pantry', externalId: 'rolled-oats'),
      name: 'Rolled oats',
      provenance: Provenance(retrievedAt: DateTime.utc(2026)),
    ),
    Food(
      identity: FoodIdentity(providerId: 'pantry', externalId: 'brown-rice'),
      name: 'Brown rice',
      provenance: Provenance(retrievedAt: DateTime.utc(2026)),
    ),
  ];

  @override
  Future<ProviderSearchPage> search(
    ProviderSearchRequest request,
    ProviderRequestOptions options,
  ) async {
    final query = request.query.toLowerCase();
    final matches = _foods
        .where((food) => food.name.toLowerCase().contains(query))
        .toList();
    return ProviderSearchPage(
      foods: matches.take(request.pageSize),
      totalCount: BigInt.from(matches.length),
    );
  }
}

Future<void> main() async {
  final client = await OpenFoodClient.create(providers: [PantryProvider()]);
  try {
    final result = await client.search('oats');
    for (final group in result.items) {
      final food = group.primary;
      print('${food.name} (${food.identity.providerId})');
    }
  } finally {
    await client.close();
  }
  // Callbacks into Dart keep a command-line process alive after the client
  // closes, so exit explicitly. Flutter apps do not need this.
  exit(0);
}
