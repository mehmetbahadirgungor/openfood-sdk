#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
[[ $# -ge 1 && $# -le 2 ]] || { echo 'Usage: run.sh POC_APP [PREBUILT_LIBRARY]' >&2; exit 2; }
app="$(cd "$1" && pwd)"
work="$(mktemp -d)"
registry_pid=
cleanup() {
  if [[ -n "$registry_pid" ]]; then
    kill "$registry_pid" 2>/dev/null || true
    wait "$registry_pid" 2>/dev/null || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT
mkdir -p "$work/source/openfood_poc/lib/"{native,src} "$work/installed" "$work/consumer"
cp "$root/openfood_poc.dart" "$work/source/openfood_poc/lib/"
cp -r "$app/lib/src/rust" "$work/source/openfood_poc/lib/src/"
library="${2:-$app/build/linux/x64/release/plugins/rust_lib_openfood_binding_poc/librust_lib_openfood_binding_poc.so}"
case "$library" in
  *.so) packaged=libopenfood_poc.so ;;
  *.dylib) packaged=libopenfood_poc.dylib ;;
  *.dll) packaged=openfood_poc.dll ;;
  *) echo "Unrecognized native library: $library" >&2; exit 2 ;;
esac
cp "$library" "$work/source/openfood_poc/lib/native/$packaged"
cat > "$work/source/openfood_poc/pubspec.yaml" <<'YAML'
name: openfood_poc
version: 0.1.0
publish_to: none
environment:
  sdk: '>=3.0.0 <4.0.0'
dependencies:
  flutter_rust_bridge: 2.13.0
YAML
for provider in poc_off poc_usda; do
  mkdir -p "$work/source/$provider"
  cp -r "$app/poc_packages/$provider/"{pubspec.yaml,lib} "$work/source/$provider/"
done
for package in openfood_poc poc_off poc_usda; do
  tar -czf "$work/$package.tar.gz" -C "$work/source/$package" .
  mkdir "$work/installed/$package"
  tar -xzf "$work/$package.tar.gz" -C "$work/installed/$package"
done
cp "$root/consumer.dart" "$work/consumer/"
cd "$work/consumer"
cat > pubspec.yaml <<'YAML'
name: openfood_poc_consumer
publish_to: none
environment:
  sdk: '>=3.0.0 <4.0.0'
dependencies:
  openfood_poc: {path: ../installed/openfood_poc}
  poc_off: {path: ../installed/poc_off}
  poc_usda: {path: ../installed/poc_usda}
YAML
dart_path="$(command -v dart)"
vm="$(dirname "$dart_path")/cache/dart-sdk/bin/dart"
[[ -x "$vm" ]] || vm="$dart_path"
runtime="$(dirname "$vm")"
if PATH="$runtime" command -v cargo >/dev/null || PATH="$runtime" command -v rustc >/dev/null; then
  echo 'Consumer PATH must exclude Rust tooling' >&2
  exit 1
fi
if [[ "${POC_HOSTED:-0}" == 1 ]]; then
  "${PYTHON:-python3}" "$root/pub-server.py" "$work" "$work/port" >"$work/registry.log" 2>&1 &
  registry_pid=$!
  for i in {1..300}; do
    [[ -s "$work/port" ]] && break
    kill -0 "$registry_pid" 2>/dev/null || break
    sleep 0.1
  done
  if [[ ! -s "$work/port" ]]; then
    echo 'Disposable Pub registry failed to start' >&2
    cat "$work/registry.log" >&2
    exit 1
  fi
  registry="http://127.0.0.1:$(cat "$work/port")"
  sed '/^dependencies:/,$d' pubspec.yaml > "$work/hosted-manifest.yaml"
  mv "$work/hosted-manifest.yaml" pubspec.yaml
  cat >> pubspec.yaml <<YAML
dependencies:
  openfood_poc: {hosted: '$registry', version: 0.1.0}
  poc_off: {hosted: '$registry', version: 0.0.1}
  poc_usda: {hosted: '$registry', version: 0.0.1}
YAML
  PATH="$runtime" "$vm" pub get
  for package in openfood_poc poc_off poc_usda; do
    grep -A7 "^  $package:" pubspec.lock | grep -F "$registry" >/dev/null
    grep -F "GET /archive/$package" "$work/registry.log" >/dev/null
  done
  echo 'PASS Dart Pub downloaded all three packages from a clean hosted registry'
else
  PATH="$runtime" "$vm" pub get --offline
fi
PATH="$runtime" "$vm" consumer.dart
