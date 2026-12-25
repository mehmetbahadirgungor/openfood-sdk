import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

// The callback port has no public setting for isolate lifetime. The exact
// flutter_rust_bridge version is pinned, so these internal APIs are stable.
// ignore_for_file: implementation_imports
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show BaseHandler, ExternalLibrary;
import 'package:flutter_rust_bridge/src/generalized_frb_rust_binding/generalized_frb_rust_binding.dart'
    show GeneralizedFrbRustBinding;
import 'package:flutter_rust_bridge/src/main_components/port_manager.dart'
    show DartHandlerPortManager, PortManager;

import 'generated/frb_generated.dart' show RustLibApi, RustLibApiImpl;
import 'generated/frb_generated.io.dart' show RustLibWire;

/// Creates the binding API for [library], or null to use the default one.
RustLibApi? createBridgeApi(ExternalLibrary? library) {
  if (library == null) return null;
  final handler = BaseHandler();
  final binding = GeneralizedFrbRustBinding(library);
  return RustLibApiImpl(
    handler: handler,
    wire: RustLibWire.fromExternalLibrary(library),
    generalizedFrbRustBinding: binding,
    portManager: _CallbackPortManager(binding, handler),
  );
}

/// Receives provider and ranker callbacks without keeping the isolate alive.
///
/// The default port stays open for the life of the isolate, so a program that
/// registered a Dart callback could never exit. A pending SDK operation has its
/// own port, which keeps the isolate alive while callbacks are still needed.
class _CallbackPortManager extends PortManager {
  _CallbackPortManager(super.binding, super.handler)
    : _messages = DartHandlerPortManager(binding, handler);

  final DartHandlerPortManager _messages;
  late final _port = RawReceivePort(
    (Object? message) => _messages.onData(message! as List<Object?>),
    'openfood_callbacks',
  )..keepIsolateAlive = false;

  @override
  int get dartHandlerPort => _port.sendPort.nativePort;

  @override
  void dispose() => _port.close();
}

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
  // `dart build` bundles, standalone AOT executables, and Flutter apps do not
  // carry the Dart VM's package URI resolver. The build hook's libraries are
  // placed relative to the executable, in a layout that depends on the platform.
  final executableDir = File(Platform.resolvedExecutable).parent.uri;
  final candidates = <Uri>[
    executableDir.resolve('lib/openfood/$relative'),
    executableDir.resolve('lib/$fileName'),
    executableDir.resolve('lib/$relative'),
    if (Platform.isWindows) executableDir.resolve(fileName),
    executableDir.resolve('../lib/$fileName'),
    executableDir.resolve('Frameworks/$stem.framework/$stem'),
    executableDir.resolve('../Frameworks/$stem.framework/$stem'),
    executableDir.resolve('../Frameworks/$fileName'),
    // `flutter test` runs in the package root and copies the libraries here.
    if (Platform.environment['FLUTTER_TEST'] == 'true')
      Directory.current.uri.resolve(
        'build/native_assets/${Platform.operatingSystem}/$fileName',
      ),
  ];
  for (final candidate in candidates) {
    if (await File.fromUri(candidate).exists()) {
      return candidate.toFilePath();
    }
  }
  // Libraries can stay inside the APK, so only the dynamic linker finds them.
  if (Platform.isAndroid) {
    return package == 'openfood' ? fileName : _androidProviderPath(fileName);
  }
  return null;
}

/// Asks the Android linker where it found a provider library.
///
/// Providers are only loaded from an absolute path. The result can point into an
/// APK, such as `/data/app/.../base.apk!/lib/arm64-v8a/libexample.so`.
String? _androidProviderPath(String fileName) {
  final Pointer<Void> symbol;
  try {
    symbol = DynamicLibrary.open(fileName).lookup('openfood_provider_v1_call');
  } on ArgumentError {
    return null;
  }
  final process = DynamicLibrary.process();
  final malloc = process
      .lookupFunction<
        Pointer<Void> Function(Size),
        Pointer<Void> Function(int)
      >('malloc');
  final free = process
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('free');
  final dladdr = process
      .lookupFunction<
        Int Function(Pointer<Void>, Pointer<_DlInfo>),
        int Function(Pointer<Void>, Pointer<_DlInfo>)
      >('dladdr');
  final info = malloc(sizeOf<_DlInfo>()).cast<_DlInfo>();
  if (info == nullptr) return null;
  try {
    if (dladdr(symbol, info) == 0 || info.ref.fileName == nullptr) return null;
    final bytes = info.ref.fileName;
    var length = 0;
    while (bytes[length] != 0) {
      length++;
    }
    final path = utf8.decode(bytes.asTypedList(length));
    return path.startsWith('/') ? path : null;
  } finally {
    free(info.cast());
  }
}

/// The `Dl_info` structure from `dlfcn.h`.
final class _DlInfo extends Struct {
  external Pointer<Uint8> fileName;
  external Pointer<Void> baseAddress;
  external Pointer<Uint8> symbolName;
  external Pointer<Void> symbolAddress;
}

Future<Uri?> _resolvePackageUri(Uri asset) async {
  try {
    return await Isolate.resolvePackageUri(asset);
  } on UnsupportedError {
    // Flutter's embedder may omit the Dart VM's package resolver.
    return null;
  }
}
