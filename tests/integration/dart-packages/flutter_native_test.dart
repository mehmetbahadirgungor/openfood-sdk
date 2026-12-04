import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'archived_providers.dart' as sdk;

void main() {
  test('installed official providers load in the Flutter process', () {
    final paths = Platform.environment;
    return sdk.verifyArchiveProviders(
      coreLibraryPath: paths['OPENFOOD_DART_LIBRARY']!,
      offLibraryPath: paths['OPENFOOD_OFF_LIBRARY']!,
      usdaLibraryPath: paths['OPENFOOD_USDA_LIBRARY']!,
    );
  });
}
