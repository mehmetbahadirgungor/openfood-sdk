#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
simulator=
application=
registry_pid=
cleanup() {
  if [[ -n "$simulator" ]]; then
    if [[ -n "$application" ]]; then
      xcrun simctl terminate "$simulator" "$application" 2>/dev/null || true
    fi
    xcrun simctl shutdown "$simulator" 2>/dev/null || true
    xcrun simctl delete "$simulator" 2>/dev/null || true
  fi
  if [[ -n "$registry_pid" ]]; then
    kill "$registry_pid" 2>/dev/null || true
    wait "$registry_pid" 2>/dev/null || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT

if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
  echo 'The prebuilt iOS simulator package fixture requires an Apple silicon macOS runner.' >&2
  exit 2
fi

export TMPDIR="$work"
POC_BOOTSTRAP_ONLY=1 bash "$root/run.sh" | tee "$work/bootstrap.log"
app="$(sed -n 's/^Experiment directory: //p' "$work/bootstrap.log")/openfood_binding_poc"
POC_SKIP_LINUX_BUILD=1 bash "$root/run-packages.sh" "$app"

cd "$app"
crate_target="$(cargo metadata --format-version 1 --no-deps --manifest-path rust/Cargo.toml | python3 -c '
import json, sys
package = json.load(sys.stdin)["packages"][0]
target = next(target for target in package["targets"] if "staticlib" in target["kind"])
print(target["name"])
')"
cargo build --release --manifest-path rust/Cargo.toml --target aarch64-apple-ios-sim
rust_library="rust/target/aarch64-apple-ios-sim/release/lib$crate_target.a"
[[ -s "$rust_library" ]]
file "$rust_library"

packages="$work/packages"
core="$packages/openfood_poc_ios"
mkdir -p "$core/lib/src" "$core/ios/Classes" "$core/ios/Libraries"
cp -R lib/src/rust "$core/lib/src/"
cp "$rust_library" "$core/ios/Libraries/libopenfood_binding_poc.a"
cat >"$core/pubspec.yaml" <<'YAML'
name: openfood_poc_ios
version: 0.1.0
publish_to: none
environment:
  sdk: '>=3.0.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
  flutter_rust_bridge: 2.13.0
flutter:
  plugin:
    platforms:
      ios:
        pluginClass: OpenFoodPocPlugin
YAML
cat >"$core/lib/openfood_poc.dart" <<'DART'
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated_io.dart'
    show ExternalLibrary;
import 'src/rust/frb_generated.dart';
export 'src/rust/api/poc_registry.dart';

Future<void> initializeOpenFoodPoc() => RustLib.init(
      externalLibrary: ExternalLibrary.process(iKnowHowToUseIt: true),
    );
DART
cat >"$core/ios/Classes/OpenFoodPocPlugin.swift" <<'SWIFT'
import Flutter
import UIKit

public final class OpenFoodPocPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {}
}
SWIFT
cat >"$core/ios/openfood_poc_ios.podspec" <<'RUBY'
Pod::Spec.new do |s|
  s.name             = 'openfood_poc_ios'
  s.version          = '0.1.0'
  s.summary          = 'Prebuilt OpenFood Rust core for the iOS simulator PoC.'
  s.description      = 'A temporary hosted Pub package used by the OpenFood POC-007 acceptance fixture.'
  s.homepage         = 'https://github.com/mehmetbahadirgungor/openfood-sdk'
  s.author           = 'OpenFood SDK contributors'
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.vendored_libraries = 'Libraries/libopenfood_binding_poc.a'
  s.dependency 'Flutter'
  s.platform = :ios, '13.0'
  s.swift_version = '5.0'
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386',
    'OTHER_LDFLAGS' => '$(inherited) -force_load ${PODS_TARGET_SRCROOT}/Libraries/libopenfood_binding_poc.a',
  }
end
RUBY
for provider in poc_off poc_usda; do
  mkdir -p "$packages/$provider"
  cp "$app/poc_packages/$provider/pubspec.yaml" "$packages/$provider/"
  cp -R "$app/poc_packages/$provider/lib" "$packages/$provider/"
done
for package in openfood_poc_ios poc_off poc_usda; do
  tar -czf "$work/$package.tar.gz" -C "$packages/$package" .
done

python3 "$root/prebuilt/pub-server.py" "$work" "$work/port" >"$work/pub-registry.log" 2>&1 &
registry_pid=$!
for attempt in {1..300}; do
  [[ -s "$work/port" ]] && break
  kill -0 "$registry_pid" 2>/dev/null || break
  sleep 0.1
done
if [[ ! -s "$work/port" ]]; then
  echo 'Disposable Pub registry failed to start.' >&2
  cat "$work/pub-registry.log" >&2
  exit 1
fi
registry="http://127.0.0.1:$(cat "$work/port")"

consumer="$work/consumer"
flutter create --platforms=ios --no-pub --org org.openfood "$consumer"
cd "$consumer"
cat >pubspec.yaml <<YAML
name: openfood_poc_consumer
publish_to: none
environment:
  sdk: '>=3.0.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
  openfood_poc_ios: {hosted: '$registry', version: 0.1.0}
  poc_off: {hosted: '$registry', version: 0.0.1}
  poc_usda: {hosted: '$registry', version: 0.0.1}
YAML

python3 - "$root" "$work/consumer/lib/main.dart" <<'PYTHON'
from pathlib import Path
import sys

root, output = map(Path, sys.argv[1:])
source = (root / "lib/poc_packages.dart").read_text()
source = "import 'dart:io';\n" + source.replace(
    "import 'package:flutter/material.dart';",
    "import 'package:flutter/material.dart';\n"
    "import 'package:openfood_poc_ios/openfood_poc.dart';",
)
source = source.replace("import 'src/rust/api/poc_registry.dart';\n", "")
source = source.replace("import 'src/rust/frb_generated.dart';\n", "")
if source.count("await RustLib.init();") != 1:
    raise SystemExit("Expected the Flutter fixture to initialize RustLib exactly once")
source = source.replace("await RustLib.init();", "await initializeOpenFoodPoc();")
marker = "  debugPrint(result);"
if source.count(marker) != 1:
    raise SystemExit("Expected a single Flutter fixture result marker")
source = source.replace(
    marker,
    "  await File('${Directory.systemTemp.path}/openfood-poc-result.txt')"
    ".writeAsString(result);\n" + marker,
)
output.write_text(source)
PYTHON

rust_bin_dirs=:
for tool in cargo rustc rustup; do
  executable="$(type -P "$tool" || true)"
  if [[ -n "$executable" ]]; then
    rust_bin="$(dirname "$executable")"
    case "$rust_bin_dirs" in
      *":$rust_bin:"*) ;;
      *) rust_bin_dirs="$rust_bin_dirs$rust_bin:" ;;
    esac
  fi
done
consumer_path=
while IFS= read -r path_entry; do
  skip=false
  case "$rust_bin_dirs" in
    *":$path_entry:"*) skip=true ;;
  esac
  if [[ "$skip" == false ]]; then
    if [[ -z "$consumer_path" ]]; then
      consumer_path="$path_entry"
    else
      consumer_path="$consumer_path:$path_entry"
    fi
  fi
done < <(printf '%s' "$PATH" | tr ':' '\n')
if [[ -z "$consumer_path" ]]; then
  echo 'Could not prepare the Rust-free consumer PATH.' >&2
  exit 1
fi
for tool in cargo rustc rustup; do
  if PATH="$consumer_path" command -v "$tool" >/dev/null 2>&1; then
    echo "Rust tooling remains on the consumer PATH: $tool" >&2
    exit 1
  fi
done
export PATH="$consumer_path"
export CARGO_HOME="$work/empty-cargo-home"
export RUSTUP_HOME="$work/empty-rustup-home"
mkdir -p "$CARGO_HOME" "$RUSTUP_HOME"
flutter pub get
for package in openfood_poc_ios poc_off poc_usda; do
  grep -A7 "^  $package:" pubspec.lock | grep -F "$registry" >/dev/null
  grep -F "GET /archive/$package" "$work/pub-registry.log" >/dev/null
done
echo 'PASS Flutter installed three hosted iOS packages with cargo, rustc and rustup absent from PATH.'
flutter build ios --simulator --debug --no-pub -t lib/main.dart

bundle="$consumer/build/ios/iphonesimulator/Runner.app"
application="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$bundle/Info.plist")"
runtime="$(xcrun simctl list runtimes available -j | /usr/bin/python3 -c '
import json, sys
print(next(r["identifier"] for r in json.load(sys.stdin)["runtimes"] if "SimRuntime.iOS" in r["identifier"]))')"
simulator="$(xcrun simctl create OpenFoodFlutterPrebuiltPoc com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$runtime")"
xcrun simctl boot "$simulator"
xcrun simctl bootstatus "$simulator" -b
xcrun simctl install "$simulator" "$bundle"
container="$(xcrun simctl get_app_container "$simulator" "$application" data)"
result_file="$container/tmp/openfood-poc-result.txt"
xcrun simctl launch --console "$simulator" "$application" >"$work/console.log" 2>&1 &
launch=$!
for attempt in {1..60}; do
  if [[ -s "$result_file" ]]; then
    grep -F 'PASS POC-004A: separate Dart packages and retained callbacks' "$result_file"
    echo 'PASS prebuilt Flutter iOS package installed and executed without Rust tooling.'
    exit 0
  fi
  if grep -F 'PASS POC-004A: separate Dart packages and retained callbacks' "$work/console.log"; then
    echo 'PASS prebuilt Flutter iOS package installed and executed without Rust tooling.'
    exit 0
  fi
  if ! kill -0 "$launch" 2>/dev/null || grep -Fq 'FAIL POC-004A' "$work/console.log"; then
    break
  fi
  sleep 1
done
cat "$work/console.log" >&2
exit 1
