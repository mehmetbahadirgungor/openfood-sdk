import 'dart:js_interop';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_web.dart'
    show ExternalLibrary;

/// Browser contexts have no isolate lifetime to manage, so use the default API.
Null createBridgeApi(ExternalLibrary library) => null;

@JS('openfoodDartBridgeReady')
external JSPromise<JSAny?>? get _wasmReady;

Future<String?> bundledNativeLibraryPath(String package, String stem) async =>
    null;

Future<ExternalLibrary> loadOpenFoodLibrary(String? nativePath) async {
  if (nativePath != null) {
    throw UnsupportedError('A native library path requires a native Dart VM.');
  }
  final ready = _wasmReady;
  if (ready == null) {
    throw StateError(
      'Load the OpenFood Web bootstrap before starting the app.',
    );
  }
  await ready.toDart;
  return const ExternalLibrary(
    debugInfo: 'OpenFood Web',
    wasmBindgenName: 'openfood_dart_wasm',
  );
}
