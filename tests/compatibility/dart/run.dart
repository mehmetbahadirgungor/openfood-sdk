import 'dart:convert';
import 'dart:io';

import 'package:openfood/openfood.dart';
import 'package:openfood_off/openfood_off.dart';
import 'package:openfood_usda/openfood_usda.dart';

void expectTrue(bool condition, String message) {
  if (!condition) {
    throw StateError('Dart compatibility assertion failed: $message');
  }
}

Future<void> main() async {
  final base = Platform.environment['OPENFOOD_COMPAT_BASE_URL']!;
  final expectedPath =
      Platform.environment['OPENFOOD_COMPAT_EXPECTED'] ?? 'tests/compatibility/expected.json';
  final expected = jsonDecode(await File(expectedPath).readAsString()) as Map<String, dynamic>;
  final coreLib = Platform.environment['OPENFOOD_DART_LIBRARY']!;
  final offLib = Platform.environment['OPENFOOD_OFF_LIBRARY']!;
  final usdaLib = Platform.environment['OPENFOOD_USDA_LIBRARY']!;

  final commonFixture = jsonDecode(
    await File(expected['common_food_fixture'] as String).readAsString(),
  ) as Map<String, dynamic>;
  final commonFood = Food.fromJson(commonFixture);
  expectTrue(commonFood.name == expected['common_food_name'], 'common/food.json name');
  expectTrue(commonFood.gtin?.value == expected['common_food_gtin'], 'common/food.json gtin');

  final clientConfig = const ClientConfig(
    resilience: ResilienceConfig(
      timeout: Duration(seconds: 10),
      maxRetries: 0,
    ),
    logLevel: LogLevel.none,
  );
  final client = await OpenFoodClient.create(
    nativeLibraryPath: coreLib,
    config: clientConfig,
    providers: [
      OpenFoodFactsProvider(
        libraryPath: offLib,
        userAgent: 'OpenFood Compatibility/0.1 (contact@example.invalid)',
        productBase: Uri.parse('$base/off'),
        searchBase: Uri.parse('$base/off'),
      ),
      UsdaProvider.withProxy(
        libraryPath: usdaLib,
        baseUrl: Uri.parse('$base/usda/fdc/v1'),
      ),
    ],
  );

  try {
    final gtin = expected['off_barcode'] as String;
    final offLookup = await client.getByBarcode(
      gtin,
      options: QueryOptions(providers: const ['off'], profile: DataProfile.nutrition),
    );
    final offFood = offLookup.items.single.primary;
    expectTrue(offFood.identity.providerId == 'off', 'OFF provider id');
    expectTrue(offFood.name == expected['off_name'], 'OFF product name');
    expectTrue(offFood.provenance.license == expected['off_license'], 'OFF license');
    final set = offFood.nutrition!.per100g!;
    expectTrue(set.basis == NutritionBasis.standardAmount, 'OFF per100g basis');
    expectTrue(set.protein?.value == (expected['off_protein_g'] as num).toDouble(), 'OFF protein');
    expectTrue(
      set.energyKcal?.value == (expected['off_energy_kcal'] as num).toDouble(),
      'OFF energy kcal',
    );
    expectTrue(set.energyKj?.value == (expected['off_energy_kj'] as num).toDouble(), 'OFF energy kJ');

    final usdaLookup = await client.getById(
      expected['usda_id'] as String,
      provider: 'usda',
      options: QueryOptions(profile: DataProfile.nutrition),
    );
    final usdaFood = usdaLookup.items.single.primary;
    expectTrue(usdaFood.identity.providerId == 'usda', 'USDA provider id');
    expectTrue(usdaFood.name == expected['usda_name'], 'USDA food name');
    expectTrue(usdaFood.provenance.license == expected['usda_license'], 'USDA license');
    final usdaSet = usdaFood.nutrition!.per100g!;
    expectTrue(
      usdaSet.protein?.value == (expected['usda_protein_g'] as num).toDouble(),
      'USDA protein',
    );
    expectTrue(usdaSet.fat == null && usdaSet.energyKcal == null, 'USDA missing fat/kcal');
    expectTrue(
      usdaSet.energyAtwaterGeneral?.value ==
          (expected['usda_energy_atwater_general'] as num).toDouble(),
      'USDA Atwater general',
    );
    expectTrue(
      usdaSet.energyAtwaterSpecific?.value ==
          (expected['usda_energy_atwater_specific'] as num).toDouble(),
      'USDA Atwater specific',
    );

    final batch = await client.getBatch([expected['usda_batch_id'] as String], provider: 'usda');
    final found = switch (batch.items.single.outcome) {
      BatchFound(food: final food) => food,
      _ => null,
    };
    expectTrue(found?.name == expected['usda_batch_name'], 'USDA batch name');

    final page = await client.search(
      expected['search_query'] as String,
      options: QueryOptions(pageSize: 5),
    );
    expectTrue(page.items.length >= 2, 'multi-provider search count');
    expectTrue(
      page.providerResults.every((r) => r.outcome is! ProviderFailure),
      'multi-provider search has no failed providers',
    );
    expectTrue(
      page.items.any((g) => g.primary.identity.providerId == 'off') &&
          page.items.any((g) => g.primary.identity.providerId == 'usda'),
      'multi-provider search includes off and usda',
    );
  } finally {
    await client.close();
  }

  for (final spec in [
    ('err-429', ErrorCode.rateLimit, 5000),
    ('err-503', ErrorCode.providerUnavailable, null),
    ('err-parse', ErrorCode.parse, null),
  ]) {
    final errClient = await OpenFoodClient.create(
      nativeLibraryPath: coreLib,
      config: clientConfig,
      providers: [
        OpenFoodFactsProvider(
          libraryPath: offLib,
          userAgent: 'OpenFood Compatibility/0.1 (contact@example.invalid)',
          productBase: Uri.parse('$base/${spec.$1}'),
          searchBase: Uri.parse('$base/${spec.$1}'),
        ),
      ],
    );
    try {
      final res = await errClient.getByBarcode(expected['off_barcode'] as String);
      final err = res.providerResults.single.outcome.error;
      expectTrue(err != null && err.code == spec.$2, 'error code for ${spec.$1}');
      expectTrue(
        err!.details?.retryAfterMillis?.toInt() == spec.$3,
        'retryAfterMillis for ${spec.$1}',
      );
    } finally {
      await errClient.close();
    }
  }

  print('PASS Dart compatibility runner');
}
