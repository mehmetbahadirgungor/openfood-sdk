import 'dart:io';

import 'package:openfood/openfood.dart';
import 'package:openfood_off/openfood_off.dart';
import 'package:openfood_usda/openfood_usda.dart';

Future<void> main() => verifyArchiveProviders();

Future<void> verifyArchiveProviders({
  String? coreLibraryPath,
  String? offLibraryPath,
  String? usdaLibraryPath,
}) async {
  const userAgent = 'OpenFood Fixture/0.1 (contact@example.invalid)';
  final loopback = Uri.parse('https://127.0.0.1:9');
  final proxy = loopback.replace(path: '/fdc/v1');
  final off = offLibraryPath == null
      ? await OpenFoodFactsProvider.fromPackage(
          userAgent: userAgent,
          productBase: loopback,
          searchBase: loopback,
        )
      : OpenFoodFactsProvider(
          libraryPath: offLibraryPath,
          userAgent: userAgent,
          productBase: loopback,
          searchBase: loopback,
        );
  final usda = usdaLibraryPath == null
      ? await UsdaProvider.proxyFromPackage(baseUrl: proxy)
      : UsdaProvider.withProxy(libraryPath: usdaLibraryPath, baseUrl: proxy);
  final invalidLibrary = NativeFoodProvider(
    id: 'off',
    libraryPath: '/nonexistent-openfood-fixture-provider.so',
    configuration: const {},
  );
  final client = await OpenFoodClient.create(
    nativeLibraryPath: coreLibraryPath,
    providers: [off, usda],
  );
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
    stdout.writeln('PASS independent OFF and USDA Dart archives');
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
