import 'package:openfood/openfood.dart';
import 'package:openfood_off/openfood_off.dart';
import 'package:openfood_usda/openfood_usda.dart';

Future<void> main() async {
  final loopback = Uri.parse('https://127.0.0.1:9');
  final off = await OpenFoodFactsProvider.fromPackage(
    userAgent: 'OpenFood Fixture/0.1 (contact@example.invalid)',
    productBase: loopback,
    searchBase: loopback,
  );
  final usda = await UsdaProvider.proxyFromPackage(
    baseUrl: loopback.replace(path: '/fdc/v1'),
  );
  final invalidLibrary = NativeFoodProvider(
    id: 'off',
    libraryPath: '/nonexistent-openfood-fixture-provider.so',
    configuration: const {},
  );
  final client = await OpenFoodClient.create(providers: [off, usda]);
  try {
    final registry = {
      for (final provider in await client.providers) provider.id: provider,
    };
    if (registry.length != 2 ||
        registry['off']?.capabilities.batchSupport !=
            BatchSupport.sdkEmulated ||
        registry['usda']?.capabilities.batchSupport != BatchSupport.native) {
      throw StateError(
        'Both independently loaded providers must share one registry.',
      );
    }
    for (final id in ['off', 'usda']) {
      // The SDK accepts the ID as text but both provider adapters reject the dot.
      final lookup = await client.getById('fixture.invalid', provider: id);
      if (lookup.items.isNotEmpty ||
          lookup.providerResults.single.outcome.error?.code !=
              ErrorCode.invalidRequest) {
        throw StateError(
          'Missing typed provider failure after dispatching to $id.',
        );
      }
    }
    await _expectFailure(
      () => client.registerProvider(invalidLibrary),
      ErrorCode.invalidRequest,
      reason: InvalidRequestReason.duplicateProvider,
    );
    await client.removeProvider('off');
    if ((await client.providers).single.id != 'usda') {
      throw StateError('Removing OFF changed another provider registration.');
    }
    print('PASS independent OFF and USDA Dart archives');
  } finally {
    await client.close();
  }
  await _expectFailure(
    () => client.registerProvider(invalidLibrary),
    ErrorCode.clientClosed,
  );
}

Future<void> _expectFailure(
  Future<void> Function() call,
  ErrorCode code, {
  InvalidRequestReason? reason,
}) async {
  try {
    await call();
  } on SdkError catch (error) {
    if (error.code == code && error.details.invalidRequest == reason) return;
    rethrow;
  }
  throw StateError(
    'Expected ${code.value} before loading the native provider.',
  );
}
