#!/usr/bin/env bash
set -euo pipefail

# Run against the disposable app from experiment 01, not a production project.
if [[ $# -ne 1 ]]; then
  echo "Usage: bash run-packages.sh /path/to/openfood_binding_poc" >&2
  exit 2
fi
cd "$1"
if [[ ! -f flutter_rust_bridge.yaml || ! -f rust/src/api/simple.rs ]] ||
   ! grep -q '^name: openfood_binding_poc$' pubspec.yaml ||
   ! grep -q 'poc_roundtrip' rust/src/api/simple.rs; then
  echo "Expected the disposable experiment 01 project." >&2
  exit 2
fi

for provider in off usda; do
  package="poc_$provider"
  mkdir -p "poc_packages/$package/lib"
  cat > "poc_packages/$package/pubspec.yaml" <<YAML
name: $package
version: 0.0.1
publish_to: none
environment:
  sdk: '>=3.0.0 <4.0.0'
YAML
  cat > "poc_packages/$package/lib/$package.dart" <<DART
Future<String> search(String query) async {
  await Future<void>.delayed(const Duration(milliseconds: 30));
  return '$provider:' + query;
}
DART
  flutter pub add "$package" --path="poc_packages/$package"
done

cat > rust/src/api/poc_registry.rs <<'RUST'
use flutter_rust_bridge::DartFnFuture;
use std::collections::BTreeMap;
use std::sync::{Arc, LazyLock, Mutex};

type Callback = Arc<dyn Fn(String) -> DartFnFuture<String> + Send + Sync + 'static>;

// Experiment-only global registry, not the production instance architecture.
static PROVIDERS: LazyLock<Mutex<BTreeMap<String, Callback>>> =
    LazyLock::new(|| Mutex::new(BTreeMap::new()));

pub async fn poc_package_register(
    id: String,
    callback: impl Fn(String) -> DartFnFuture<String> + Send + Sync + 'static,
) -> bool {
    let mut registry = PROVIDERS.lock().expect("registry lock");
    if registry.contains_key(&id) {
        return false;
    }
    registry.insert(id, Arc::new(callback));
    true
}

pub async fn poc_package_search(query: String) -> Vec<String> {
    // Clone handles, never hold a synchronous mutex across an await.
    let callbacks: Vec<Callback> = PROVIDERS
        .lock()
        .expect("registry lock")
        .values()
        .cloned()
        .collect();
    let mut results = Vec::new();
    for callback in callbacks {
        results.push(callback(query.clone()).await);
    }
    results
}

pub async fn poc_package_remove(id: String) -> bool {
    let removed = PROVIDERS.lock().expect("registry lock").remove(&id);
    removed.is_some()
}
RUST

if ! grep -q '^pub mod poc_registry;' rust/src/api/mod.rs; then
  printf '\npub mod poc_registry;\n' >> rust/src/api/mod.rs
fi
if ! grep -q '^stop_on_error:' flutter_rust_bridge.yaml; then
  printf '\nstop_on_error: true\n' >> flutter_rust_bridge.yaml
fi

cat > lib/poc_packages.dart <<'DART'
import 'package:flutter/material.dart';
import 'package:poc_off/poc_off.dart' as off;
import 'package:poc_usda/poc_usda.dart' as usda;
import 'src/rust/api/poc_registry.dart';
import 'src/rust/frb_generated.dart';

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  String result;
  try {
    await RustLib.init();
    check(await pocPackageRegister(id: 'off', callback: off.search),
        'OFF registration failed');
    check(await pocPackageRegister(id: 'usda', callback: usda.search),
        'USDA registration failed');

    final first = await pocPackageSearch(query: 'apple')
        .timeout(const Duration(seconds: 10));
    check(first.join(',') == 'off:apple,usda:apple', 'Unexpected first results: $first');

    final second = await pocPackageSearch(query: 'milk')
        .timeout(const Duration(seconds: 10));
    check(second.join(',') == 'off:milk,usda:milk', 'Unexpected second results: $second');

    check(await pocPackageRemove(id: 'off'), 'OFF removal failed');
    final third = await pocPackageSearch(query: 'rice')
        .timeout(const Duration(seconds: 10));
    check(third.join(',') == 'usda:rice', 'Unexpected third results: $third');

    check(await pocPackageRemove(id: 'usda'), 'USDA removal failed');
    check((await pocPackageSearch(query: 'rice')
        .timeout(const Duration(seconds: 10))).isEmpty, 'Registry not empty');
    result = 'PASS POC-004A: separate Dart packages and retained callbacks';
  } catch (error, stack) {
    result = 'FAIL POC-004A: $error';
    debugPrintStack(stackTrace: stack);
  }
  debugPrint(result);
  runApp(MaterialApp(home: Scaffold(body: Center(child: Text(result)))));
}
DART

flutter_rust_bridge_codegen generate
flutter run -d linux -t lib/poc_packages.dart
