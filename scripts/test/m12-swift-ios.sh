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

for mode in core off usda both; do
    consumer="$work/$mode"
    dependencies='.package(path: "../openfood"),'
    products='.product(name: "OpenFood", package: "openfood"),'
    if [[ $mode == off || $mode == both ]]; then
        dependencies+='.package(path: "../openfood-off"),'
        products+='.product(name: "OpenFoodOff", package: "openfood-off"),'
    fi
    if [[ $mode == usda || $mode == both ]]; then
        dependencies+='.package(path: "../openfood-usda"),'
        products+='.product(name: "OpenFoodUsda", package: "openfood-usda"),'
    fi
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
    cat > "$consumer/Package.swift" <<SWIFT
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OpenFoodSimulatorConsumer",
    platforms: [.iOS(.v16)],
    products: [.executable(name: "OpenFoodSimulatorFixture", targets: ["OpenFoodSimulatorFixture"])],
    dependencies: [$dependencies],
    targets: [.executableTarget(name: "OpenFoodSimulatorFixture", dependencies: [$products])]
)
SWIFT
    (
        cd -- "$consumer"
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin
        for tool in cargo rustc rustup; do
            if command -v "$tool" >/dev/null; then exit 1; fi
        done
        xcodebuild build -scheme OpenFoodSimulatorFixture -configuration Release \
            -destination "platform=iOS Simulator,id=$simulator" -derivedDataPath "$consumer/derived" \
            CODE_SIGNING_ALLOWED=NO
        executable="$consumer/derived/Build/Products/Release-iphonesimulator/OpenFoodSimulatorFixture"
        xcrun lipo -info "$executable"
        xcrun vtool -show-build "$executable"
        codesign --force --sign - "$executable"
        SIMCTL_CHILD_OPENFOOD_FIXTURE_HTTPS_URL="https://127.0.0.1:$port" \
        SIMCTL_CHILD_DYLD_FRAMEWORK_PATH="$runtime" \
            xcrun simctl spawn "$simulator" "$executable" "$root/tests/fixtures/common/food.json" \
            | tee "$consumer/runtime.log"
        grep -Fx -- "$expected" "$consumer/runtime.log"
    )
done
