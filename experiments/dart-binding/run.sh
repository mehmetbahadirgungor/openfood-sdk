#!/usr/bin/env bash
set -euo pipefail

for command in flutter cargo rustc flutter_rust_bridge_codegen; do
  if ! command -v "$command" >/dev/null 2>&1; then
    echo "Missing prerequisite: $command" >&2
    exit 1
  fi
done

rustc --version
cargo --version
flutter --version
flutter_rust_bridge_codegen --version

work="$(mktemp -d "${TMPDIR:-/tmp}/openfood-poc.XXXXXXXX")"
echo "Experiment directory: $work"
cd "$work"
flutter_rust_bridge_codegen create openfood_binding_poc
cd openfood_binding_poc

cat >> rust/src/api/simple.rs <<'RUST'

use flutter_rust_bridge::DartFnFuture;

pub fn poc_echo(query: String) -> String {
    format!("rust:{query}")
}

pub async fn poc_roundtrip(
    query: String,
    callback: impl Fn(String) -> DartFnFuture<String>,
) -> String {
    let response = callback(query).await;
    format!("rust:{response}")
}
RUST

cat > lib/main.dart <<'DART'
import 'package:flutter/material.dart';
import 'src/rust/api/simple.dart';
import 'src/rust/frb_generated.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  String result;
  try {
    await RustLib.init();
    final echo = await pocEcho(query: 'apple');
    if (echo != 'rust:apple') {
      throw StateError('Unexpected echo: $echo');
    }

    var callbackCount = 0;
    final response = await pocRoundtrip(
      query: 'apple',
      callback: (query) async {
        callbackCount++;
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return 'dart-provider:$query';
      },
    ).timeout(const Duration(seconds: 10));

    if (response != 'rust:dart-provider:apple' || callbackCount != 1) {
      throw StateError('Unexpected response or callback count: '
          '$response / $callbackCount');
    }

    result = 'PASS POC-001/002/003';
  } catch (error, stack) {
    result = 'FAIL: $error';
    debugPrintStack(stackTrace: stack);
  }
  debugPrint(result);
  runApp(MaterialApp(
    home: Scaffold(body: Center(child: Text(result))),
  ));
}
DART

printf '\nstop_on_error: true\n' >> flutter_rust_bridge.yaml
flutter_rust_bridge_codegen generate
grep -q 'pocRoundtrip' lib/src/rust/api/simple.dart
if [[ "${POC_BOOTSTRAP_ONLY:-0}" != 1 ]]; then
  flutter run -d linux
fi
