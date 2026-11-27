#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"
mkdir -p rust/src/api lib
cat > pubspec.yaml <<'YAML'
name: openfood_binding_poc
version: 0.1.0
publish_to: none
environment:
  sdk: ^3.3.0
dependencies:
  flutter_rust_bridge: 2.13.0
YAML
cat > rust/Cargo.toml <<'TOML'
[package]
name = "openfood_binding_poc"
version = "0.1.0"
edition = "2021"
[lib]
crate-type = ["cdylib"]
[dependencies]
flutter_rust_bridge = "=2.13.0"
anyhow = "=1.0.105"
TOML
cat > flutter_rust_bridge.yaml <<'YAML'
rust_input: crate::api
rust_root: rust/
dart_output: lib/src/rust
stop_on_error: true
web: false
YAML
printf 'pub mod api;\nmod frb_generated;\n' > rust/src/lib.rs
printf 'pub mod simple;\n' > rust/src/api/mod.rs
touch rust/src/frb_generated.rs
cat > rust/src/api/simple.rs <<'RUST'
use flutter_rust_bridge::DartFnFuture;

pub async fn poc_roundtrip(query: String, callback: impl Fn(String) -> DartFnFuture<String>) -> String {
    callback(query).await
}
RUST
dart pub get
POC_NATIVE_ONLY=1 bash "$root/../run-packages.sh" "$work"
rust_target="${POC_RUST_TARGET:-}"
if [[ -n "$rust_target" ]]; then
  cargo build --manifest-path "$work/rust/Cargo.toml" --target "$rust_target"
  library_path="$work/rust/target/$rust_target/debug"
else
  cargo build --manifest-path "$work/rust/Cargo.toml"
  library_path="$work/rust/target/debug"
fi
case "$(uname -s)" in
  Linux) library=libopenfood_binding_poc.so ;;
  Darwin) library=libopenfood_binding_poc.dylib ;;
  MINGW*|MSYS*|CYGWIN*) library=openfood_binding_poc.dll ;;
  *) exit 2 ;;
esac
if [[ "$rust_target" == x86_64-apple-darwin ]]; then
  file "$library_path/$library"
  file "$library_path/$library" | grep -Eqi 'x86_64'
fi
POC_HOSTED="${POC_HOSTED:-1}" bash "$root/run.sh" "$work" "$library_path/$library"
