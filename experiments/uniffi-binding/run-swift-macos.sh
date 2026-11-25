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
# UniFFI 0.29.4's async callback glue requires Swift 5 language mode.
swiftc -swift-version 5 -parse-as-library -emit-library -emit-module \
  -module-name OpenFoodPocBinding -emit-module-path "$generated/OpenFoodPocBinding.swiftmodule" \
  -I "$generated" -Xcc "-fmodule-map-file=$generated/openfood_poc_uniffiFFI.modulemap" \
  -L "$build" -lopenfood_poc_uniffi -Xlinker -rpath -Xlinker "$build" \
  -Xlinker -install_name -Xlinker '@rpath/libOpenFoodPocBinding.dylib' \
  "$generated/openfood_poc_uniffi.swift" -o "$generated/libOpenFoodPocBinding.dylib"
swiftc -swift-version 6 -parse-as-library \
  -I "$generated" -Xcc "-fmodule-map-file=$generated/openfood_poc_uniffiFFI.modulemap" \
  -L "$generated" -lOpenFoodPocBinding -Xlinker -rpath -Xlinker "$generated" \
  Consumer.swift -o "$work/consumer"
PATH="$work" "$work/consumer"
