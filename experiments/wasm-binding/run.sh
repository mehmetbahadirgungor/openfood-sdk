#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: bash run.sh /path/to/openfood_binding_poc" >&2
  exit 2
fi

for command in flutter flutter_rust_bridge_codegen wasm-pack; do
  if ! command -v "$command" >/dev/null 2>&1; then
    echo "Missing prerequisite: $command" >&2
    exit 1
  fi
done

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
app="$(cd "$1" && pwd)"
if [[ ! -f "$app/rust/src/api/poc_registry.rs" ]] ||
   ! grep -q '^name: openfood_binding_poc$' "$app/pubspec.yaml"; then
  echo "Run the Dart package experiment first on the disposable app." >&2
  exit 2
fi

cp "$script_dir/web-runtime.dart" "$app/lib/poc_web.dart"
cd "$app"
flutter_rust_bridge_codegen build-web
flutter build web --release --no-web-resources-cdn --no-pub -t lib/poc_web.dart
echo "Browser bundle: $app/build/web"
echo "Verify it with: node experiments/wasm-binding/chromium-test.cjs "$app/build/web""
