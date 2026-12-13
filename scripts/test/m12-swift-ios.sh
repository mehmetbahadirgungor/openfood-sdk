#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
if [[ $# != 1 || $(uname -s) != Darwin ]]; then
    printf '%s\n' 'Usage on macOS: bash scripts/test/m12-swift-ios.sh <existing-swift-archive-directory>' >&2
    exit 2
fi
archives=$(cd -- "$1" && pwd)
work=$(mktemp -d)
simulator=''
sim_created=false
cleanup() {
    if [[ $sim_created == true ]]; then xcrun simctl delete "$simulator" 2>/dev/null || true; fi
    rm -rf -- "$work"
}
trap cleanup EXIT

selection=$(python3 "$root/experiments/ios-simulator/discover.py")
IFS=$'\t' read -r simulator sim_created <<<"$selection"
test -n "$simulator"
state=$(python3 "$root/experiments/ios-simulator/discover.py" --state "$simulator")
if [[ $state != Booted && $state != Booting ]]; then xcrun simctl boot "$simulator"; fi
xcrun simctl bootstatus "$simulator" -b

for name in openfood openfood-off openfood-usda; do
    tar -xzf "$archives/$name-swift-0.1.0.tar.gz" -C "$work"
done
runtime="$work/frameworks"
mkdir -- "$runtime"
python3 - "$work" "$(uname -m)" "$simulator" <<'PY'
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys

root, arch = Path(sys.argv[1]), sys.argv[2]
for name in ('openfood-off', 'openfood-usda'):
    xcframework, = (root / name / 'Native').glob('*.xcframework')
    info = plistlib.loads((xcframework / 'Info.plist').read_bytes())
    selected, = (library for library in info['AvailableLibraries']
                 if library['SupportedPlatform'] == 'ios'
                 and library.get('SupportedPlatformVariant') == 'simulator'
                 and arch in library['SupportedArchitectures'])
    framework = xcframework / selected['LibraryIdentifier'] / selected['LibraryPath']
    shutil.copytree(framework, root / 'frameworks' / framework.name, symlinks=True)
devices = json.loads(subprocess.check_output(['xcrun', 'simctl', 'list', 'devices', '--json']))['devices']
for runtime, entries in devices.items():
    for entry in entries:
        if entry['udid'] == sys.argv[3]:
            print(f'{entry["name"]} / {runtime}')
            raise SystemExit(0)
raise SystemExit('Selected iOS simulator is no longer available')
PY

# Allocate a local port which refuses TLS without requiring a trust override.
python3 - "$work/port" <<'PY' &
from pathlib import Path
import socket
import sys

with socket.socket() as listener:
    listener.bind(('127.0.0.1', 0))
    listener.listen()
    Path(sys.argv[1]).write_text(f'{listener.getsockname()[1]}\n', encoding='ascii')
    while True:
        with listener.accept()[0]:
            pass
PY
listener=$!
trap 'kill "$listener" 2>/dev/null || true; wait "$listener" 2>/dev/null || true; cleanup' EXIT
for _ in {1..100}; do
    if [[ -s $work/port ]]; then break; fi
    if ! kill -0 "$listener" 2>/dev/null; then exit 1; fi
    sleep 0.05
done
read -r port < "$work/port"

host_arch=$(uname -m)
for mode in core off usda both; do
    consumer="$work/$mode"
    mkdir -p "$consumer/Sources/OpenFoodSimulatorFixture"
    if [[ $mode == core ]]; then
        fixture="$root/packages/swift/openfood/Tests/client_consumer.swift"
        expected='PASS OpenFood typed Swift client and custom provider'
    else
        fixture="$root/packages/swift/tests/installed_providers.swift"
        expected="PASS SwiftPM installed providers $mode"
        if [[ $mode == both ]]; then expected='PASS SwiftPM installed providers off,usda'; fi
    fi
    cp -- "$fixture" "$consumer/Sources/OpenFoodSimulatorFixture/Fixture.swift"
    project=$(python3 "$root/scripts/test/m12-swift-ios-project.py" "$consumer" "$mode")
    (
        cd -- "$consumer"
        export PATH="${OPENFOOD_SIMULATOR_CONSUMER_PATH:-/usr/bin:/bin:/usr/sbin:/sbin}"
        for tool in cargo rustc rustup; do
            if command -v "$tool" >/dev/null; then
                printf 'Unexpected Rust tool on SwiftPM simulator consumer PATH: %s\n' "$tool" >&2
                exit 1
            fi
        done
        schemes_json=$(xcodebuild -project "$project" -list -json)
        python3 - "$schemes_json" <<'PY'
import json
import sys

raw = sys.argv[1]
start = raw.find("{")
if start == -1:
    raise SystemExit(f"Expected JSON output from xcodebuild -list -json, got: {raw!r}")
listing, _ = json.JSONDecoder().raw_decode(raw, start)
schemes = listing.get("project", {}).get("schemes", [])
if "OpenFoodSimulatorFixture" not in schemes:
    raise SystemExit(f"Expected shared scheme OpenFoodSimulatorFixture, found: {schemes}")
PY
        xcodebuild -project "$project" -scheme OpenFoodSimulatorFixture -configuration Release \
            -destination "platform=iOS Simulator,id=$simulator" -derivedDataPath "$consumer/derived" \
            ONLY_ACTIVE_ARCH=YES ARCHS="$host_arch" CODE_SIGNING_ALLOWED=NO build
        executable="$consumer/derived/Build/Products/Release-iphonesimulator/OpenFoodSimulatorFixture"
        test -x "$executable"
        actual_arch=$(xcrun lipo -archs "$executable" | tr -d '\r')
        if [[ $actual_arch != "$host_arch" ]]; then
            printf 'Expected %s simulator binary, found %s\n' "$host_arch" "$actual_arch" >&2
            exit 1
        fi
        vtool_output=$(xcrun vtool -show-build "$executable")
        printf '%s\n' "$vtool_output"
        if ! grep -Eqi 'platform[[:space:]]+(IOSSIMULATOR|IOS_SIMULATOR|7)([[:space:]]|$)' <<< "$vtool_output"; then
            printf '%s\n' 'Simulator executable did not record the iOS Simulator build platform.' >&2
            exit 1
        fi
        if ! grep -Eq 'minos[[:space:]]+16\.0([[:space:]]|$)' <<< "$vtool_output"; then
            printf '%s\n' 'Simulator executable did not record minimum iOS deployment target 16.0.' >&2
            exit 1
        fi
        codesign --force --sign - "$executable"
        SIMCTL_CHILD_OPENFOOD_FIXTURE_HTTPS_URL="https://127.0.0.1:$port" \
        SIMCTL_CHILD_DYLD_FRAMEWORK_PATH="$runtime" \
            xcrun simctl spawn "$simulator" "$executable" "$root/tests/fixtures/common/food.json" \
            | tee "$consumer/runtime.log"
        grep -Fx -- "$expected" "$consumer/runtime.log"
    )
done
