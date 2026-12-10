import 'dart:js_interop';

import 'package:openfood/openfood.dart';
import 'package:openfood_off/openfood_off.dart';
import 'package:openfood_usda/openfood_usda.dart';

@JS('openfoodM12Setting')
external JSString _setting(JSString name);

@JS('openfoodM12DartResult')
external void _result(JSBoolean passed);

String setting(String name) => _setting(name.toJS).toDart;

Future<void> main() async {
  bool passed = false;
  try {
    final client = await OpenFoodClient.create(
      config: const ClientConfig(
        resilience: ResilienceConfig(
          timeout: Duration(seconds: 8),
          maxRetries: 0,
        ),
        logLevel: LogLevel.none,
      ),
      providers: [
        OpenFoodFactsProvider.forWeb(
          productBase: Uri.parse(setting('offProductBase')),
          searchBase: Uri.parse(setting('offSearchBase')),
        ),
        UsdaProvider.proxyForWeb(baseUrl: Uri.parse(setting('usdaProxyBase'))),
      ],
    );
    try {
      Future<bool> check(
        String provider,
        Future<List<FoodGroup>> Function() lookup,
      ) async {
        try {
          return (await lookup()).any(
            (food) =>
                food.primary.identity.providerId == provider &&
                food.primary.name.isNotEmpty,
          );
        } catch (_) {
          return false;
        }
      }

      final results = [
        await check(
          'off',
          () async => (await client.getByBarcode(
            setting('offBarcode'),
            options: QueryOptions(providers: const ['off']),
          )).items,
        ),
        await check(
          'off',
          () async => (await client.search(
            setting('offQuery'),
            options: QueryOptions(pageSize: 1, providers: const ['off']),
          )).items,
        ),
        await check(
          'usda',
          () async => (await client.getById(
            setting('usdaFoodId'),
            provider: 'usda',
          )).items,
        ),
        await check(
          'usda',
          () async => (await client.search(
            setting('usdaQuery'),
            options: QueryOptions(pageSize: 1, providers: const ['usda']),
          )).items,
        ),
      ];
      passed = results.every((passed) => passed);
    } finally {
      await client.close();
    }
  } catch (_) {
    passed = false;
  }
  _result(passed.toJS);
}
