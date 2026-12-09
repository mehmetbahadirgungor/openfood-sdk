import 'dart:io';

import 'package:openfood/openfood.dart';
import 'package:openfood_usda/openfood_usda.dart';
import 'package:test/test.dart';

import 'providers.dart';

void main() {
  test(
    'registers independently packaged native providers',
    verifyArchiveProviders,
  );

  test('also registers explicit native libraries', () async {
    await verifyArchiveProviders(
      offLibraryPath: Platform.environment['OPENFOOD_OFF_LIBRARY']!,
      usdaLibraryPath: Platform.environment['OPENFOOD_USDA_LIBRARY']!,
    );
  });

  test(
    'registers the USDA native API-key configuration without using the network',
    () async {
      final client = await OpenFoodClient.create(
        providers: [await UsdaProvider.fromPackage(apiKey: 'fixture-key')],
      );
      try {
        expect((await client.providers).single.id, 'usda');
      } finally {
        await client.close();
      }
    },
  );
}
