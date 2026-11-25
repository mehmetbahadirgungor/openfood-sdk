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
if [[ "${POC_HOSTED_PROVIDERS:-0}" == 1 ]]; then
  work="$(mktemp -d)"
  registry_pid=
  cleanup() {
    if [[ -n "$registry_pid" ]]; then
      kill "$registry_pid" 2>/dev/null || true
      wait "$registry_pid" 2>/dev/null || true
    fi
    cp "$work/pubspec.yaml" "$app/pubspec.yaml"
    cp "$work/pubspec.lock" "$app/pubspec.lock"
    cp "$work/package_config.json" "$app/.dart_tool/package_config.json"
    rm -rf "$work"
  }
  cp pubspec.yaml pubspec.lock .dart_tool/package_config.json "$work/"
  trap cleanup EXIT
  for package in poc_off poc_usda; do
    tar -czf "$work/$package.tar.gz" -C "$app/poc_packages/$package" .
  done
  python3 "$script_dir/../dart-binding/prebuilt/pub-server.py" "$work" "$work/port" >"$work/registry.log" 2>&1 &
  registry_pid=$!
  for attempt in {1..50}; do
    [[ -s "$work/port" ]] && break
    sleep 0.1
  done
  registry="http://127.0.0.1:$(cat "$work/port")"
  python3 - "$registry" <<'PYTHON'
from pathlib import Path
import sys

pubspec = Path("pubspec.yaml")
manifest = pubspec.read_text()
for package in ("poc_off", "poc_usda"):
    path = f"  {package}:\n    path: poc_packages/{package}\n"
    if path not in manifest:
        raise SystemExit(f"Expected the disposable path dependency {package}")
    manifest = manifest.replace(
        path, f"  {package}:\n    hosted: {sys.argv[1]}\n    version: 0.0.1\n"
    )
pubspec.write_text(manifest)
PYTHON
  flutter pub get
  for package in poc_off poc_usda; do
    grep -A7 "^  $package:" pubspec.lock | grep -F "$registry" >/dev/null
    grep -F "GET /archive/$package" "$work/registry.log" >/dev/null
  done
  echo 'PASS FRB Web resolved both provider archives through hosted Pub'
fi
flutter_rust_bridge_codegen build-web
flutter build web --release --no-web-resources-cdn --no-pub -t lib/poc_web.dart
echo "Browser bundle: $app/build/web"
echo "Verify it with: node experiments/wasm-binding/chromium-test.cjs "$app/build/web""
