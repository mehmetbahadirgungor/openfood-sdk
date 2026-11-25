import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_web.dart'
    show ExternalLibrary;

import 'src/rust/api/poc_registry.dart';
import 'src/rust/frb_generated.dart';

export 'src/rust/api/poc_registry.dart';
export 'src/rust/api/simple.dart';

/// Connect to the WASM instance initialized by the external web bootstrap.
Future<void> initializeOpenFood() =>
    RustLib.init(externalLibrary: const ExternalLibrary(debugInfo: 'OpenFood Web'));

typedef FoodProvider = Future<String> Function(String query);

final class OpenFoodWebClient {
  OpenFoodWebClient._(this._registry);
  final PocRegistry _registry;

  static Future<OpenFoodWebClient> create() async =>
      OpenFoodWebClient._(await pocRegistryCreate());

  Future<bool> register(String id, FoodProvider provider) =>
      pocPackageRegister(registry: _registry, id: id, callback: provider);

  Future<bool> remove(String id) => pocPackageRemove(registry: _registry, id: id);

  Future<List<String>> search(String query) =>
      pocPackageSearch(registry: _registry, query: query);
}
