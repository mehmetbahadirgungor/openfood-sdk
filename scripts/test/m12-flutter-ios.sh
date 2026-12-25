#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
if [[ $# != 2 || $(uname -s) != Darwin || ( $1 != simulator && $1 != device ) ]]; then
    printf '%s\n' 'Usage on macOS: bash scripts/test/m12-flutter-ios.sh <simulator|device> <existing-directory>' >&2
    exit 2
fi
mode=$1
stage=$(cd -- "$2" && pwd)
source scripts/package/remap-rustflags.sh
flutter=$(command -v -- "${FLUTTER:-flutter}")
export IPHONEOS_DEPLOYMENT_TARGET=16.0
simulator=''
app_id=''
launch_pid=''
sim_created=false
if [[ $mode == simulator ]]; then
    sdk=iphonesimulator
    case "$(uname -m)" in
        arm64) target=aarch64-apple-ios-sim ;;
        x86_64) target=x86_64-apple-ios ;;
        *) exit 2 ;;
    esac
    work=$(mktemp -d)
else
    sdk=iphoneos
    target=aarch64-apple-ios
    work="$stage/ios-work"
    mkdir -- "$work"
fi
cleanup() {
    if [[ -n $simulator && -n $app_id ]]; then
        xcrun simctl terminate "$simulator" "$app_id" 2>/dev/null || true
        xcrun simctl uninstall "$simulator" "$app_id" 2>/dev/null || true
    fi
    if [[ -n $launch_pid ]]; then
        kill "$launch_pid" 2>/dev/null || true
        wait "$launch_pid" 2>/dev/null || true
    fi
    if [[ $sim_created == true ]]; then
        xcrun simctl delete "$simulator" 2>/dev/null || true
    fi
    if [[ $mode == simulator ]]; then rm -rf -- "$work"; fi
}
trap cleanup EXIT

rustup target add "$target"
SDKROOT=$(xcrun --sdk "$sdk" --show-sdk-path) cargo build --locked --release --target "$target" -p openfood-dart-bridge
target_dir=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
archive="$target_dir/$target/release/libopenfood_dart_bridge.a"
test -s "$archive"
cp -- "$archive" "$stage/libopenfood_dart_bridge-$target.a"
bash scripts/package/dart.sh "$stage/dart"

app="$work/consumer"
"$flutter" create --platforms ios --no-pub --project-name openfood_pantrypreflight \
    --org org.openfood.sdk "$app"
mkdir -p "$app/sdk/openfood" "$app/ios/Runner/Libraries"
tar -xzf "$stage"/dart/openfood-[0-9]*.tar.gz -C "$app/sdk/openfood"
cp -- "$archive" "$app/ios/Runner/Libraries/"
cp -R "$root/examples/flutter/lib/." "$app/lib/"
python3 - "$root/examples/flutter/pubspec.yaml" "$app/pubspec.yaml" <<'PY'
from pathlib import Path
import sys

source, target = map(Path, sys.argv[1:])
text = source.read_text(encoding='utf-8')
path = '../../packages/dart/openfood'
if text.count(path) != 1:
    raise SystemExit('Flutter example package source changed')
target.write_text(text.replace(path, 'sdk/openfood'), encoding='utf-8')
PY
python3 - "$app/ios/Runner.xcodeproj/project.pbxproj" <<'PY'
from pathlib import Path
import re
import sys

project = Path(sys.argv[1])
contents, changed = re.subn(r'IPHONEOS_DEPLOYMENT_TARGET = [^;]+;', 'IPHONEOS_DEPLOYMENT_TARGET = 16.0;',
                            project.read_text(encoding='utf-8'))
if not changed:
    raise SystemExit('Flutter iOS project no longer declares a deployment target')
project.write_text(contents, encoding='utf-8')
PY
for config in Debug Release; do
    cat >> "$app/ios/Flutter/$config.xcconfig" <<'XCCONFIG'
IPHONEOS_DEPLOYMENT_TARGET = 16.0
OTHER_LDFLAGS = $(inherited) -force_load "$(PROJECT_DIR)/Runner/Libraries/libopenfood_dart_bridge.a" -Wl,-export_dynamic -framework Security -framework CoreFoundation
XCCONFIG
done
if [[ $mode == simulator ]]; then
    cp -- "$root/tests/integration/apple/flutter_ios_smoke.dart" "$app/lib/validation.dart"
fi

(
    cd -- "$app"
    export PATH="$(dirname -- "$flutter"):/usr/bin:/bin:/usr/sbin:/sbin"
    for tool in cargo rustc rustup; do
        if command -v "$tool" >/dev/null; then
            printf 'Unexpected Rust tooling on the Flutter consumer PATH: %s\n' "$tool" >&2
            exit 1
        fi
    done
    "$flutter" pub get
    if [[ $mode == simulator ]]; then
        "$flutter" build ios --simulator --debug --no-pub -t lib/validation.dart
    else
        "$flutter" build ios --release --no-codesign --no-pub
    fi
)

if [[ $mode == device ]]; then
    bundle="$app/build/ios/iphoneos/Runner.app"
    xcrun vtool -show-build "$bundle/Runner"
    printf 'Unsigned physical-device release bundle: %s\n' "$bundle"
    printf 'Open %s/ios/Runner.xcworkspace to apply local Xcode development signing.\n' "$app"
    exit 0
fi

# The shared selector discovers an available iPhone and records its actual runtime.
selection=$(python3 "$root/experiments/ios-simulator/discover.py")
IFS=$'\t' read -r simulator sim_created <<<"$selection"
test -n "$simulator"
state=$(python3 "$root/experiments/ios-simulator/discover.py" --state "$simulator")
if [[ $state != Booted && $state != Booting ]]; then xcrun simctl boot "$simulator"; fi
xcrun simctl bootstatus "$simulator" -b
python3 - "$simulator" <<'PY'
import json
import subprocess
import sys

devices = json.loads(subprocess.check_output(['xcrun', 'simctl', 'list', 'devices', '--json']))['devices']
for runtime, entries in devices.items():
    for entry in entries:
        if entry['udid'] == sys.argv[1]:
            print(f'{entry["name"]} / {runtime}')
            raise SystemExit(0)
raise SystemExit('Selected iOS simulator is no longer available')
PY

bundle="$app/build/ios/iphonesimulator/Runner.app"
app_id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$bundle/Info.plist")
xcrun vtool -show-build "$bundle/Runner"
xcrun simctl install "$simulator" "$bundle"
container=$(xcrun simctl get_app_container "$simulator" "$app_id" data)
result="$container/tmp/openfood-m12-ios.txt"
rm -f -- "$result"
xcrun simctl launch --console "$simulator" "$app_id" > "$work/simulator.log" 2>&1 &
launch_pid=$!
for _ in {1..60}; do
    if [[ -s $result ]]; then break; fi
    if ! kill -0 "$launch_pid" 2>/dev/null; then break; fi
    sleep 1
done
if [[ ! -s $result ]]; then
    cat -- "$work/simulator.log" >&2
    exit 1
fi
grep -Fx 'PASS Flutter iOS installed OpenFood consumer' "$result"
cp -- "$result" "$stage/flutter-ios-simulator-result.txt"
tar -czf "$stage/openfood-pantry-ios-simulator.app.tar.gz" -C "$(dirname -- "$bundle")" Runner.app
