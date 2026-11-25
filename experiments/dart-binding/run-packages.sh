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
  if ! grep -qE "^  $package:" pubspec.yaml; then
    if [[ "${POC_NATIVE_ONLY:-0}" == 1 ]]; then
      dart pub add --offline "$package" --path="poc_packages/$package"
    else
      flutter pub add --offline "$package" --path="poc_packages/$package"
    fi
  fi
done

cat > rust/src/api/poc_registry.rs <<'RUST'
use flutter_rust_bridge::DartFnFuture;
use std::collections::BTreeMap;
use std::sync::{Arc, Mutex, atomic::{AtomicU32, Ordering}};

type ProviderFn = dyn Fn(String) -> DartFnFuture<String> + Send + Sync + 'static;

struct Callback {
    handler: Box<ProviderFn>,
    released: Arc<AtomicU32>,
}

impl Drop for Callback {
    fn drop(&mut self) {
        self.released.fetch_add(1, Ordering::Relaxed);
    }
}

// Each SDK instance owns its callbacks. This is an experiment-only model of the
// approved per-instance lifecycle, not production SDK code.
pub struct PocRegistry {
    providers: Mutex<BTreeMap<String, Arc<Callback>>>,
    released: Arc<AtomicU32>,
}

pub fn poc_registry_create() -> PocRegistry {
    PocRegistry {
        providers: Mutex::new(BTreeMap::new()),
        released: Arc::new(AtomicU32::new(0)),
    }
}

pub async fn poc_package_register(
    registry: &PocRegistry,
    id: String,
    callback: impl Fn(String) -> DartFnFuture<String> + Send + Sync + 'static,
) -> bool {
    let mut providers = registry.providers.lock().expect("registry lock");
    if providers.contains_key(&id) {
        return false;
    }
    providers.insert(id, Arc::new(Callback {
        handler: Box::new(callback),
        released: Arc::clone(&registry.released),
    }));
    true
}

pub async fn poc_package_search(registry: &PocRegistry, query: String) -> Vec<String> {
    // Clone handles, never hold a synchronous mutex across an await.
    let callbacks: Vec<Arc<Callback>> = registry
        .providers
        .lock()
        .expect("registry lock")
        .values()
        .cloned()
        .collect();
    let mut results = Vec::new();
    for callback in callbacks {
        results.push((callback.handler)(query.clone()).await);
    }
    results
}

pub fn poc_registry_released(registry: &PocRegistry) -> u32 {
    registry.released.load(Ordering::Relaxed)
}

pub async fn poc_package_remove(registry: &PocRegistry, id: String) -> bool {
    let removed = registry.providers.lock().expect("registry lock").remove(&id);
    removed.is_some()
}

pub enum PocErrorCode {
    ProviderFailed,
    Cancelled,
    TimedOut,
}

pub struct PocOutcome {
    pub value: Option<String>,
    pub error: Option<PocErrorCode>,
}

pub async fn poc_typed_call(
    query: String,
    callback: impl Fn(String) -> DartFnFuture<PocOutcome>,
) -> PocOutcome {
    callback(query).await
}


type AbortCallback = Box<dyn Fn(PocErrorCode) -> DartFnFuture<()> + Send + Sync + 'static>;

pub struct PocCancellation {
    callback: Mutex<Option<AbortCallback>>,
}

pub fn poc_cancellation_create(
    callback: impl Fn(PocErrorCode) -> DartFnFuture<()> + Send + Sync + 'static,
) -> PocCancellation {
    PocCancellation { callback: Mutex::new(Some(Box::new(callback))) }
}

pub async fn poc_abort(cancellation: &PocCancellation, reason: PocErrorCode) -> bool {
    let callback = cancellation.callback.lock().expect("abort lock").take();
    if let Some(callback) = callback {
        callback(reason).await;
        return true;
    }
    false
}

RUST

if ! grep -q '^anyhow =' rust/Cargo.toml; then
  awk '{print} /^flutter_rust_bridge =/ {print "anyhow = \"=1.0.105\""}' \
    rust/Cargo.toml > rust/Cargo.toml.next
  mv rust/Cargo.toml.next rust/Cargo.toml
fi
if ! grep -q 'pub async fn poc_provider_call' rust/src/api/simple.rs; then
  cat >> rust/src/api/simple.rs <<'RUST'

pub async fn poc_provider_call(
    query: String,
    callback: impl Fn(String) -> DartFnFuture<String>,
) -> anyhow::Result<String> {
    let response = callback(query).await;
    if let Some(message) = response.strip_prefix("error:") {
        anyhow::bail!(message.to_owned());
    }
    let Some(value) = response.strip_prefix("ok:") else {
        anyhow::bail!("invalid provider response envelope");
    };
    Ok(value.to_owned())
}
RUST
fi

if ! grep -q '^pub mod poc_registry;' rust/src/api/mod.rs; then
  printf '\npub mod poc_registry;\n' >> rust/src/api/mod.rs
fi
if ! grep -q '^stop_on_error:' flutter_rust_bridge.yaml; then
  printf '\nstop_on_error: true\n' >> flutter_rust_bridge.yaml
fi

if [[ "${POC_NATIVE_ONLY:-0}" != 1 ]]; then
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
    final registry = await pocRegistryCreate();
    check(await pocPackageRegister(registry: registry, id: 'off', callback: off.search),
        'OFF registration failed');
    check(await pocPackageRegister(registry: registry, id: 'usda', callback: usda.search),
        'USDA registration failed');

    final first = await pocPackageSearch(registry: registry, query: 'apple')
        .timeout(const Duration(seconds: 10));
    check(first.join(',') == 'off:apple,usda:apple', 'Unexpected first results: $first');

    final second = await pocPackageSearch(registry: registry, query: 'milk')
        .timeout(const Duration(seconds: 10));
    check(second.join(',') == 'off:milk,usda:milk', 'Unexpected second results: $second');

    check(await pocPackageRemove(registry: registry, id: 'off'), 'OFF removal failed');
    final third = await pocPackageSearch(registry: registry, query: 'rice')
        .timeout(const Duration(seconds: 10));
    check(third.join(',') == 'usda:rice', 'Unexpected third results: $third');

    check(await pocPackageRemove(registry: registry, id: 'usda'), 'USDA removal failed');
    check((await pocPackageSearch(registry: registry, query: 'rice')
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
fi

flutter_rust_bridge_codegen generate
if [[ "${POC_NATIVE_ONLY:-0}" != 1 && "${POC_SKIP_LINUX_BUILD:-0}" != 1 ]]; then
  flutter build linux --release --no-pub -t lib/poc_packages.dart
fi
