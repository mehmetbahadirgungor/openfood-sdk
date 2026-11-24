#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: bash run-headless.sh /path/to/openfood_binding_poc" >&2
  exit 2
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
app="$(cd "$1" && pwd)"
core="$app/build/linux/x64/release/plugins/rust_lib_openfood_binding_poc/librust_lib_openfood_binding_poc.so"
off="$app/poc_packages/poc_native_off/native/libpoc_native_off.so"
usda="$app/poc_packages/poc_native_usda/native/libpoc_native_usda.so"

for path in "$app/.dart_tool/package_config.json" "$core" "$off" "$usda"; do
  if [[ ! -f "$path" ]]; then
    echo "Missing $path; build the disposable Flutter app and native packages first." >&2
    exit 2
  fi
done

cp "$script_dir/headless-runtime.dart" "$app/lib/poc_headless.dart"
cd "$app"
dart_bin="$(command -v dart)"
if [[ -z "$dart_bin" ]]; then
  echo "Dart is required to run the disposable consumer harness." >&2
  exit 2
fi
dart_vm="$(dirname "$dart_bin")/cache/dart-sdk/bin/dart"
if [[ ! -x "$dart_vm" ]]; then
  dart_vm="$dart_bin"
fi
runtime_path="$(dirname "$dart_vm")"
for tool in cargo rustc; do
  if /usr/bin/bash -c 'PATH="$1" command -v "$2" >/dev/null 2>&1' \
      _ "$runtime_path" "$tool"; then
    echo "POC-007 runtime check must not expose $tool on PATH." >&2
    exit 2
  fi
done

env PATH="$runtime_path" \
  OPENFOOD_RUST_LIB="$core" \
  POC_NATIVE_OFF="$off" \
  POC_NATIVE_USDA="$usda" \
  POC_NO_RUST_TOOLCHAIN=1 \
  "$dart_vm" --packages="$app/.dart_tool/package_config.json" \
  "$app/lib/poc_headless.dart"
