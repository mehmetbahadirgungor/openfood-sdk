import 'dart:async';

import 'package:openfood/openfood.dart';

/// An offline provider for the example's synthetic pantry records.
final class PantryProvider extends FoodProvider {
  const PantryProvider({
    this.responseDelay = const Duration(milliseconds: 650),
  });

  static const providerId = 'pantry-fixture';

  final Duration responseDelay;

  @override
  String get id => providerId;

  @override
  ProviderCapabilities get capabilities => const ProviderCapabilities(
    textSearch: true,
    idLookup: true,
    pagination: true,
  );

  @override
  Future<ProviderSearchPage> search(
    ProviderSearchRequest request,
    ProviderRequestOptions options,
  ) async {
    await _waitForResponse(options.cancellation);
    final query = request.query.toLowerCase();
    final matches = _foods
        .where((food) => food.name.toLowerCase().contains(query))
        .toList();
    final offset = request.cursor == null ? 0 : int.parse(request.cursor!);
    final end = offset + request.pageSize;
    return ProviderSearchPage(
      foods: matches.skip(offset).take(request.pageSize),
      totalCount: BigInt.from(matches.length),
      nextCursor: end < matches.length ? end.toString() : null,
    );
  }

  @override
  Future<Food?> getById(
    String externalId,
    ProviderRequestOptions options,
  ) async {
    await _waitForResponse(options.cancellation);
    for (final food in _foods) {
      if (food.identity.externalId == externalId) return food;
    }
    return null;
  }

  Future<void> _waitForResponse(CancellationSignal cancellation) async {
    if (responseDelay > Duration.zero) {
      final ready = Completer<void>();
      final timer = Timer(responseDelay, ready.complete);
      try {
        await Future.any([ready.future, cancellation.whenCancelled]);
      } finally {
        timer.cancel();
      }
    }
    if (cancellation.isCancelled) {
      throw const SdkError(ErrorCode.cancelled);
    }
  }
}

final _foods = [
  _food('PAN-001', 'Rolled oats', 12),
  _food('PAN-002', 'Steel-cut oats', 13),
  _food('PAN-003', 'Chickpeas', 8),
];

Food _food(String id, String name, double protein) => Food(
  identity: FoodIdentity(providerId: PantryProvider.providerId, externalId: id),
  name: name,
  provenance: Provenance(retrievedAt: DateTime.utc(2026, 1, 1)),
  foodType: FoodType.generic,
  nutrition: Nutrition([
    NutritionSet(
      amount: 100,
      unit: Unit.gram,
      basis: NutritionBasis.standardAmount,
      nutrients: {
        Nutrient.protein.id: NutrientAmount(
          value: protein,
          unit: Unit.gram,
          kind: NutrientValueKind.reported,
        ),
      },
    ),
  ]),
);
