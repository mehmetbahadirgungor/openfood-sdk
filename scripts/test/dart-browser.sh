#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
bindgen=${WASM_BINDGEN:-wasm-bindgen}
if [[ $("$bindgen" --version) != 'wasm-bindgen 0.2.130' ]]; then
    printf '%s\n' 'Dart Web requires wasm-bindgen 0.2.130.' >&2
    exit 1
fi

cargo build --locked -p openfood-dart-bridge --target wasm32-unknown-unknown --release
build=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
site=$(mktemp -d)
trap 'rm -rf -- "$site"' EXIT
"$bindgen" --target web --no-typescript --out-dir "$site/pkg" \
    "$build/wasm32-unknown-unknown/release/openfood_dart_bridge.wasm"
cp packages/dart/openfood/web/openfood_bootstrap.mjs "$site/pkg/"

cd packages/dart/openfood
dart pub get --offline
dart compile js --no-source-maps -O2 -o "$site/main.dart.js" test/browser/smoke.dart
cp test/browser/index.html test/browser/start.mjs "$site/"
python3 "$root/tests/integration/dart-packages/browser.py" "$site" "${CHROMIUM_BIN:-chromium}" \
    'PASS OpenFood Dart browser bridge' chromium
