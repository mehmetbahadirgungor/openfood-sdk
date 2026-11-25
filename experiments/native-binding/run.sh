#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
case "$(uname -s)" in
  Linux) prefix=lib; suffix=so; exe= ;;
  Darwin) prefix=lib; suffix=dylib; exe= ;;
  MINGW*|MSYS*|CYGWIN*) prefix=; suffix=dll; exe=.exe ;;
  *) echo "Unsupported platform" >&2; exit 2 ;;
esac
for provider in off usda; do
  POC_PROVIDER_PREFIX="$provider:" rustc --edition 2024 --crate-type cdylib \
    --crate-name "poc_native_$provider" "$root/provider.rs" \
    -o "$work/${prefix}poc_native_$provider.$suffix"
done
cargo build --locked --manifest-path "$root/Cargo.toml" --target-dir "$work/target"
PATH="$work" "$work/target/debug/openfood-poc-native$exe" \
  "$work/${prefix}poc_native_off.$suffix" "$work/${prefix}poc_native_usda.$suffix"
