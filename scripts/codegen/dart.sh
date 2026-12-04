#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
if [[ $(flutter_rust_bridge_codegen --version) != 'flutter_rust_bridge_codegen 2.13.0' ]]; then
    printf '%s\n' 'Dart bindings require flutter_rust_bridge_codegen 2.13.0.' >&2
    exit 1
fi

flutter_rust_bridge_codegen generate \
    --rust-root "$root/bindings/dart" \
    --rust-input crate::api \
    --rust-output "$root/bindings/dart/src/frb_generated.rs" \
    --dart-root "$root/packages/dart/openfood" \
    --dart-output "$root/packages/dart/openfood/lib/src/generated" \
    --wasm-bindgen-name openfood_dart_wasm \
    --no-auto-upgrade-dependency \
    --no-build-runner \
    --no-dart-fix \
    --stop-on-error

rustfmt --edition 2024 "$root/bindings/dart/src/frb_generated.rs"
