import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;

Future<ExternalLibrary?> loadOpenFoodLibrary(String? path) async {
  final libraryPath =
      path ??
      await bundledNativeLibraryPath('openfood', 'openfood_dart_bridge');
  return libraryPath == null ? null : ExternalLibrary.open(libraryPath);
}

Future<String?> bundledNativeLibraryPath(String package, String stem) async {
  final fileName = switch (Platform.operatingSystem) {
    'linux' || 'android' => 'lib$stem.so',
    'macos' => 'lib$stem.dylib',
    'windows' => '$stem.dll',
    _ => null,
  };
  if (fileName == null) return null;
  final relative = '${Abi.current()}/$fileName';
  final asset = Uri.parse('package:$package/src/native/$relative');
  final resolved = await _resolvePackageUri(asset);
  if (resolved != null &&
      resolved.scheme == 'file' &&
      await File.fromUri(resolved).exists()) {
    return resolved.toFilePath();
  }
  // Standalone AOT executables do not carry the package URI resolver.
  final executable = File(Platform.resolvedExecutable).parent.uri;
  final bundled = executable.resolve('lib/openfood/$relative');
  return await File.fromUri(bundled).exists() ? bundled.toFilePath() : null;
}

Future<Uri?> _resolvePackageUri(Uri asset) async {
  try {
    return await Isolate.resolvePackageUri(asset);
  } on UnsupportedError {
    // Flutter's embedder may omit the Dart VM's package resolver.
    return null;
  }
}
