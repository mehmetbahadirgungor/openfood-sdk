/// The Open Food Facts provider for the OpenFood SDK.
library;

import 'package:openfood/openfood.dart';

/// Registers Open Food Facts under the provider ID `off`.
final class OpenFoodFactsProvider extends NativeFoodProvider {
  /// Supply an identifying [userAgent] with an application name, version, and
  /// contact. To use compatible HTTPS hosts, set both endpoint bases.
  OpenFoodFactsProvider({
    required String libraryPath,
    required String userAgent,
    Uri? productBase,
    Uri? searchBase,
  }) : super(
         id: 'off',
         libraryPath: libraryPath,
         configuration: _configuration(userAgent, productBase, searchBase),
       );

  /// Opens the provider from its prebuilt package library.
  static Future<OpenFoodFactsProvider> fromPackage({
    required String userAgent,
    Uri? productBase,
    Uri? searchBase,
  }) async => OpenFoodFactsProvider(
    libraryPath: await NativeFoodProvider.libraryInPackage(
      package: 'openfood_off',
      stem: 'openfood_off_native',
    ),
    userAgent: userAgent,
    productBase: productBase,
    searchBase: searchBase,
  );

  static Map<String, Object?> _configuration(
    String userAgent,
    Uri? productBase,
    Uri? searchBase,
  ) {
    if (productBase == null && searchBase == null) {
      return {'user_agent': userAgent};
    }
    if (productBase == null || searchBase == null) {
      throw ArgumentError('Provide both productBase and searchBase together.');
    }
    return {
      'user_agent': userAgent,
      'endpoints': {
        'product_base': productBase.toString(),
        'search_base': searchBase.toString(),
      },
    };
  }

  /// Uses the browser's User-Agent and the separately loaded OFF Web module.
  static WebFoodProvider forWeb({Uri? productBase, Uri? searchBase}) =>
      WebFoodProvider(
        id: 'off',
        configuration: _configuration('OpenFood Web', productBase, searchBase),
      );
}
