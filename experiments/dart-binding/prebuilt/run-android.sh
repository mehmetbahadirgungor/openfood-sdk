#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
[[ $# == 4 ]] || {
  echo 'Usage: run-android.sh PRODUCER_APP X64_LIBRARY ARM64_LIBRARY OUTPUT_APK' >&2
  exit 2
}
producer="$(cd "$1" && pwd)"
x64_library="$(realpath "$2")"
arm64_library="$(realpath "$3")"
output="$(realpath -m "$4")"
flutter_bin="$(command -v flutter)"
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

name=openfood_poc_android
library=librust_lib_openfood_binding_poc.so
core="$work/core"
mkdir -p "$core/lib/src" "$core/lib/native/"{arm64-v8a,x86_64}
cp -r "$producer/lib/src/rust" "$core/lib/src/"
cp "$x64_library" "$core/lib/native/x86_64/$library"
cp "$arm64_library" "$core/lib/native/arm64-v8a/$library"
cat >"$core/pubspec.yaml" <<'YAML'
name: openfood_poc_android
version: 0.1.0
publish_to: none
environment:
  sdk: '>=3.0.0 <4.0.0'
dependencies:
  flutter_rust_bridge: 2.13.0
YAML
tar -czf "$work/$name.tar.gz" -C "$core" .
for provider in poc_off poc_usda; do
  tar -czf "$work/$provider.tar.gz" -C "$producer/poc_packages/$provider" lib pubspec.yaml
done
python3 "$root/pub-server.py" "$work" "$work/port" >"$work/registry.log" 2>&1 &
registry_pid=$!
for attempt in {1..300}; do
  [[ -s "$work/port" ]] && break
  kill -0 "$registry_pid" 2>/dev/null || break
  sleep 0.1
done
if [[ ! -s "$work/port" ]]; then
  cat "$work/registry.log" >&2
  exit 1
fi
registry="http://127.0.0.1:$(cat "$work/port")"
runtime="$work/bin"
mkdir "$runtime"
for tool in bash sh git dirname basename readlink realpath uname which flock \
  awk cat chmod cmp cp cut date env file find grep head install ln mkdir mktemp \
  mv rm sed sleep sort stat tail tar touch tr unzip wc xargs java javac; do
  executable="$(type -P "$tool" || true)"
  if [[ -n "$executable" ]]; then ln -s "$executable" "$runtime/$tool"; fi
done
if PATH="$runtime" command -v cargo || PATH="$runtime" command -v rustc; then
  echo 'Rust tooling was visible in the Android consumer stage' >&2
  exit 1
fi
PATH="$runtime" "$flutter_bin" create --platforms=android --no-pub "$work/openfood_binding_poc"
cd "$work/openfood_binding_poc"
cat >pubspec.yaml <<YAML
name: openfood_binding_poc
publish_to: none
environment:
  sdk: ^3.3.0
dependencies:
  flutter:
    sdk: flutter
  $name: {hosted: '$registry', version: 0.1.0}
  poc_off: {hosted: '$registry', version: 0.0.1}
  poc_usda: {hosted: '$registry', version: 0.0.1}
YAML
sed "s|'src/rust/|'package:$name/src/rust/|" "$producer/lib/poc_packages.dart" >lib/main.dart
cat >>android/gradle.properties <<'PROPERTIES'
org.gradle.jvmargs=-Xmx1536m -XX:MaxMetaspaceSize=512m
org.gradle.workers.max=1
org.gradle.parallel=false
org.gradle.daemon=false
PROPERTIES
PATH="$runtime" "$flutter_bin" pub get
for package in "$name" poc_off poc_usda; do
  grep -A7 "^  $package:" pubspec.lock | grep -F "$registry" >/dev/null
  grep -F "GET /archive/$package" "$work/registry.log" >/dev/null
done
python3 - "$name" <<'PY'
import json
import shutil
import sys
from pathlib import Path
from urllib.parse import unquote, urlparse

config = Path(".dart_tool/package_config.json")
package = next(p for p in json.loads(config.read_text())["packages"] if p["name"] == sys.argv[1])
root = urlparse(package["rootUri"])
directory = Path(unquote(root.path))
if not root.scheme:
    directory = config.parent / directory
shutil.copytree(directory / "lib/native", "android/app/src/main/jniLibs")
PY
PATH="$runtime" "$flutter_bin" build apk --release --no-pub --target-platform android-x64,android-arm64
cp build/app/outputs/flutter-apk/app-release.apk "$output"
echo 'PASS Flutter Android assembled both prebuilt FRB ABIs and two hosted Pub provider packages without Rust'
