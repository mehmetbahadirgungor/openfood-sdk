import 'dart:io';
import 'dart:isolate';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart'
    show ExternalLibrary;

import 'src/rust/api/poc_registry.dart';
import 'src/rust/frb_generated.dart';

typedef FoodProvider = Future<String> Function(String query);

final class OpenFoodClient {
  OpenFoodClient._(this._registry);

  final PocRegistry _registry;

  static Future<void> initialize() async {
    final name = switch (Platform.operatingSystem) {
      'linux' => 'libopenfood_poc.so',
      'macos' => 'libopenfood_poc.dylib',
      'windows' => 'openfood_poc.dll',
      _ => throw UnsupportedError(Platform.operatingSystem),
    };
    final library = await Isolate.resolvePackageUri(
      Uri.parse('package:openfood_poc/native/$name'),
    );
    if (library == null) throw StateError('Prebuilt core library is missing');
    await RustLib.init(externalLibrary: ExternalLibrary.open(library.toFilePath()));
  }

  static void shutdown() => RustLib.dispose();

  static Future<OpenFoodClient> create() async =>
      OpenFoodClient._(await pocRegistryCreate());

  Future<bool> register(String id, FoodProvider provider) =>
      pocPackageRegister(registry: _registry, id: id, callback: provider);

  Future<bool> remove(String id) => pocPackageRemove(registry: _registry, id: id);

  Future<List<String>> search(String query) =>
      pocPackageSearch(registry: _registry, query: query);
}
