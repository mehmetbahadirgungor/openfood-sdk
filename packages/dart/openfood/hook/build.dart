import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';

/// Bundles the prebuilt native library for the application's target platform.
///
/// A target without a prebuilt library is skipped instead of failing the build,
/// because Flutter builds one app for several architectures by default. The SDK
/// then reports a missing library when it is first used on that target.
void main(List<String> args) => build(args, (input, output) async {
  if (!input.config.buildCodeAssets) return;
  final code = input.config.code;
  final simulator =
      code.targetOS == OS.iOS && code.iOS.targetSdk == IOSSdk.iPhoneSimulator;
  final platform =
      '${code.targetOS.name}${simulator ? 'simulator' : ''}'
      '_${code.targetArchitecture.name}';
  final fileName = code.targetOS.dylibFileName('openfood_dart_bridge');
  final library = input.packageRoot.resolve(
    'lib/src/native/$platform/$fileName',
  );
  output.dependencies.add(library);
  if (!File.fromUri(library).existsSync()) return;
  output.assets.code.add(
    CodeAsset(
      package: input.packageName,
      name: 'src/native/openfood_dart_bridge',
      linkMode: DynamicLoadingBundled(),
      file: library,
    ),
  );
});
