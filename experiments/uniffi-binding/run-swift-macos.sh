#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$root"
cargo build --locked --target-dir "$work/target"
build="$work/target/debug"
generated="$work/generated"
"$build/generate" generate --library "$build/libopenfood_poc_uniffi.dylib" \
  --language swift --out-dir "$generated" --no-format
swiftc -swift-version 6 -parse-as-library \
  -I "$generated" -Xcc "-fmodule-map-file=$generated/openfood_poc_uniffiFFI.modulemap" \
  -L "$build" -lopenfood_poc_uniffi \
  -Xlinker -rpath -Xlinker "$build" \
  "$generated/openfood_poc_uniffi.swift" Consumer.swift -o "$work/consumer"
PATH="$work" "$work/consumer"
