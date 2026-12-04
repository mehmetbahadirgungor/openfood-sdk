/// The USDA FoodData Central provider for the OpenFood SDK.
library;

import 'package:openfood/openfood.dart';

/// Registers USDA FoodData Central under the provider ID `usda`.
final class UsdaProvider extends NativeFoodProvider {
  /// Uses a locally supplied [apiKey] with the official USDA endpoint.
  UsdaProvider({required String libraryPath, required String apiKey})
    : super(
        id: 'usda',
        libraryPath: libraryPath,
        configuration: {'access': 'api_key', 'api_key': apiKey},
      );

  /// Uses a consumer-operated HTTPS endpoint with the FoodData Central v1 API.
  UsdaProvider.withProxy({required String libraryPath, required Uri baseUrl})
    : super(
        id: 'usda',
        libraryPath: libraryPath,
        configuration: {'access': 'proxy', 'base_url': baseUrl.toString()},
      );

  /// Uses the prebuilt package library with locally supplied USDA credentials.
  static Future<UsdaProvider> fromPackage({required String apiKey}) async =>
      UsdaProvider(libraryPath: await _library(), apiKey: apiKey);

  /// Uses the prebuilt package library with a consumer-operated HTTPS endpoint.
  static Future<UsdaProvider> proxyFromPackage({required Uri baseUrl}) async =>
      UsdaProvider.withProxy(libraryPath: await _library(), baseUrl: baseUrl);

  static Future<String> _library() => NativeFoodProvider.libraryInPackage(
    package: 'openfood_usda',
    stem: 'openfood_usda_native',
  );

  /// Uses an HTTPS proxy that supplies its own FoodData Central credentials.
  static WebFoodProvider proxyForWeb({required Uri baseUrl}) => WebFoodProvider(
    id: 'usda',
    configuration: {'access': 'proxy', 'base_url': baseUrl.toString()},
  );
}
