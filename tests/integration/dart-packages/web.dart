import 'dart:js_interop';

import 'package:openfood/openfood.dart';
import 'package:openfood_off/openfood_off.dart';
import 'package:openfood_usda/openfood_usda.dart';

@JS('reportOpenFoodSmoke')
external void _report(JSString text);

@JS('openfoodFixtureLoadUsda')
external JSPromise<JSAny?> _loadUsda();

@JS('openfoodFixtureRequestPending')
external JSPromise<JSAny?> get _requestPending;

@JS('openfoodFixtureRequestAborted')
external JSPromise<JSAny?> get _requestAborted;

void _check(bool condition, String description) {
  if (!condition) throw StateError(description);
}

final class _BrowserPantry extends FoodProvider {
  @override
  String get id => 'pantry';

  @override
  ProviderCapabilities get capabilities =>
      const ProviderCapabilities(idLookup: true);

  @override
  Future<Food?> getById(
    String externalId,
    ProviderRequestOptions options,
  ) async => Food(
    identity: FoodIdentity(providerId: id, externalId: externalId),
    name: 'Browser pantry fixture',
    provenance: Provenance(retrievedAt: DateTime.utc(2026)),
  );
}

Future<void> main() async {
  try {
    final offEndpoint = Uri.parse('https://products.fixture.example');
    final usdaEndpoint = Uri.parse('https://usda.fixture.example/fdc/v1');
    final client = await OpenFoodClient.create(
      providers: [
        OpenFoodFactsProvider.forWeb(
          productBase: offEndpoint,
          searchBase: offEndpoint,
        ),
      ],
    );
    try {
      _check(
        (await client.providers).single.id == 'off',
        'OFF-only browser registry',
      );
      final usda = UsdaProvider.proxyForWeb(baseUrl: usdaEndpoint);
      try {
        await client.registerProvider(usda);
        throw StateError('USDA registered before loading its module');
      } on SdkError catch (error) {
        _check(
          error.code == ErrorCode.providerUnavailable,
          'absent browser module error',
        );
      }
      await _loadUsda().toDart;
      await client.registerProvider(usda);
      _check((await client.providers).length == 2, 'shared provider registry');

      final barcode = await client.getByBarcode(
        '0036000291452',
        options: QueryOptions(providers: ['off']),
      );
      _check(
        barcode.items.single.primary.name == 'Fixture oat drink',
        'OFF barcode',
      );
      final lookup = await client.getById(
        '90001',
        provider: 'usda',
        options: QueryOptions(profile: DataProfile.nutrition),
      );
      final food = lookup.items.single.primary;
      _check(food.name == 'Synthetic foundation oats', 'USDA lookup');
      _check(
        food.nutrition?.per100g?.protein?.value == 0,
        'USDA zero nutrient',
      );

      final token = client.cancellationToken();
      final pending = client
          .getById('90002', provider: 'usda', cancellation: token)
          .then<ErrorCode?>(
            (_) => null,
            onError: (Object error) => (error as SdkError).code,
          );
      await _requestPending.toDart;
      await client.removeProvider('usda');
      token.cancel();
      _check(await pending == ErrorCode.cancelled, 'Dart browser cancellation');
      await _requestAborted.toDart;
      _check(
        (await client.providers).single.id == 'off',
        'independent provider removal',
      );

      await client.registerProvider(_BrowserPantry());
      final pantry = await client.getById('local-oats', provider: 'pantry');
      _check(
        pantry.items.single.primary.name == 'Browser pantry fixture',
        'browser host provider callback completes locally',
      );
      try {
        await client.registerProvider(
          NativeFoodProvider(
            id: 'native',
            libraryPath: '/fixture/native-provider.so',
            configuration: const {},
          ),
        );
        throw StateError('Dart browser accepted a native provider library');
      } on SdkError catch (error) {
        _check(
          error.code == ErrorCode.unsupportedOperation,
          'browser rejects native provider paths',
        );
      }
    } finally {
      await client.close();
    }
    _report('PASS independent OFF and USDA Dart Web archives'.toJS);
  } catch (error) {
    _report('FAIL Dart Web provider archives: $error'.toJS);
  }
}
