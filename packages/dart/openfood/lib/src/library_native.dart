import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;

Future<ExternalLibrary?> loadOpenFoodLibrary(String? path) async {
  final libraryPath =
      path ??
      await bundledNativeLibraryPath('openfood', 'openfood_dart_bridge');
  if (libraryPath != null) {
    return ExternalLibrary.open(libraryPath);
  }
  // Statically linked iOS targets embed symbols in the host binary.
  if (Platform.isIOS) {
    return ExternalLibrary.process(iKnowHowToUseIt: true);
  }
  return null;
}

Future<String?> bundledNativeLibraryPath(String package, String stem) async {
  final fileName = switch (Platform.operatingSystem) {
    'linux' || 'android' => 'lib$stem.so',
    'macos' || 'ios' => 'lib$stem.dylib',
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
  // Standalone AOT executables, Flutter desktop bundles, and Apple app bundles
  // do not carry the Dart VM's package URI resolver.
  final executableDir = File(Platform.resolvedExecutable).parent.uri;
  final candidates = <Uri>[
    executableDir.resolve('lib/openfood/$relative'),
    executableDir.resolve('lib/$fileName'),
    executableDir.resolve('lib/$relative'),
    executableDir.resolve('../Frameworks/$stem.framework/$stem'),
    executableDir.resolve('../Frameworks/$fileName'),
  ];
  for (final candidate in candidates) {
    if (await File.fromUri(candidate).exists()) {
      return candidate.toFilePath();
    }
  }
  // Android APKs resolve libraries packaged in jniLibs via the dynamic linker.
  if (Platform.isAndroid) {
    return fileName;
  }
  return null;
}

Future<Uri?> _resolvePackageUri(Uri asset) async {
  try {
    return await Isolate.resolvePackageUri(asset);
  } on UnsupportedError {
    // Flutter's embedder may omit the Dart VM's package resolver.
    return null;
  }
}
