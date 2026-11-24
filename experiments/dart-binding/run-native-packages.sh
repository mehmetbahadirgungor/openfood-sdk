#!/usr/bin/env bash
set -euo pipefail
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ $# -ne 1 ]]; then
  echo "Usage: bash run-native-packages.sh /path/to/openfood_binding_poc" >&2
  exit 2
fi
cd "$1"
if [[ "$(uname -s)" != Linux ]] ||
   ! grep -q '^name: openfood_binding_poc$' pubspec.yaml ||
   [[ ! -f rust/src/api/poc_registry.rs ]]; then
  echo "Run experiment 02 successfully on the disposable Linux project first." >&2
  exit 2
fi

for provider in off usda; do
  package="poc_native_$provider"
  key="POC_NATIVE_$(printf '%s' "$provider" | tr '[:lower:]' '[:upper:]')"
  root="$PWD/poc_packages/$package"
  mkdir -p "$root/lib" "$root/native"
  cat > "$root/pubspec.yaml" <<YAML
name: $package
version: 0.0.1
publish_to: none
environment:
  sdk: '>=3.0.0 <4.0.0'
dependencies:
  ffi: ^2.1.0
YAML

  cat > "$root/native/lib.rs" <<RUST
#[unsafe(no_mangle)]
pub extern "C" fn poc_abi_version() -> u32 { 1 }

// Caller owns both buffers, which must be valid and non-overlapping.
// Only a C-compatible byte-buffer contract crosses the ABI.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn poc_search(
    query: *const u8,
    query_len: usize,
    output: *mut u8,
    output_capacity: usize,
) -> isize {
    let prefix = b"$provider:";
    if query.is_null() || output.is_null() || query_len > 4096 {
        return -1;
    }
    let Some(total) = prefix.len().checked_add(query_len) else {
        return -1;
    };
    if total > output_capacity {
        return -2;
    }
    unsafe {
        std::ptr::copy_nonoverlapping(prefix.as_ptr(), output, prefix.len());
        std::ptr::copy_nonoverlapping(query, output.add(prefix.len()), query_len);
    }
    total as isize
}
RUST

  # Two independently compiled native libraries; no dependency on the Rust core.
  rustc --edition 2024 --crate-type cdylib --crate-name "$package" \
    "$root/native/lib.rs" -o "$root/native/lib$package.so"

  cat > "$root/lib/$package.dart" <<DART
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'package:ffi/ffi.dart';

typedef _NativeSearch = IntPtr Function(
    Pointer<Uint8>, UintPtr, Pointer<Uint8>, UintPtr);
typedef _DartSearch = int Function(
    Pointer<Uint8>, int, Pointer<Uint8>, int);

DynamicLibrary _loadLibrary() {
  final path = Platform.environment['$key'];
  if (path == null || path.isEmpty) {
    throw StateError('Set $key to the independent native provider library path');
  }
  return DynamicLibrary.open(path);
}

final _library = _loadLibrary();
final _version = _library.lookupFunction<Uint32 Function(), int Function()>(
    'poc_abi_version');
final _search = _library.lookupFunction<_NativeSearch, _DartSearch>('poc_search');

Future<String> search(String query) async {
  if (_version() != 1) throw StateError('Incompatible provider ABI');
  final bytes = utf8.encode(query);
  final capacity = bytes.length + 32;
  final input = calloc<Uint8>(math.max(1, bytes.length));
  final output = calloc<Uint8>(capacity);
  try {
    input.asTypedList(bytes.length).setAll(0, bytes);
    final count = _search(input, bytes.length, output, capacity);
    if (count < 0 || count > capacity) throw StateError('Native provider failed');
    return utf8.decode(output.asTypedList(count));
  } finally {
    calloc.free(input);
    calloc.free(output);
  }
}
DART
  if ! grep -qE "^  $package:" pubspec.yaml; then
    flutter pub add --offline "$package" --path="poc_packages/$package"
  fi
done

cat > lib/poc_native_packages.dart <<'DART'
import 'package:flutter/material.dart';
import 'package:poc_native_off/poc_native_off.dart' as off;
import 'package:poc_native_usda/poc_native_usda.dart' as usda;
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
    for (final query in ['apple', 'süt', '']) {
      final values = await pocPackageSearch(registry: registry, query: query)
          .timeout(const Duration(seconds: 10));
      check(values.join(',') == 'off:$query,usda:$query',
          'Unexpected native results: $values');
    }
    check(await pocPackageRemove(registry: registry, id: 'off'), 'OFF removal failed');
    final remaining = await pocPackageSearch(registry: registry, query: 'rice')
        .timeout(const Duration(seconds: 10));
    check(remaining.join(',') == 'usda:rice', 'Unexpected remaining results');
    check(await pocPackageRemove(registry: registry, id: 'usda'), 'USDA removal failed');
    check((await pocPackageSearch(registry: registry, query: 'rice')).isEmpty, 'Registry not empty');
    result = 'PASS POC-004B: separate native Rust providers via Dart FFI';
  } catch (error, stack) {
    result = 'FAIL POC-004B: $error';
    debugPrintStack(stackTrace: stack);
  }
  debugPrint(result);
  runApp(MaterialApp(home: Scaffold(body: Center(child: Text(result)))));
}
DART

flutter build linux --release --no-pub -t lib/poc_native_packages.dart
bash "$script_dir/run-headless.sh" "$PWD"
