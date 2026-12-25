#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

# 1. Verify iOS simulator discovery matches the active Xcode iphonesimulator SDK version.
sim_bin="$work/sim-bin"
mkdir -p "$sim_bin"
cat > "$sim_bin/xcrun" <<'SH'
#!/bin/sh
if [ "$1" = '--sdk' ] && [ "$2" = 'iphonesimulator' ] && [ "$3" = '--show-sdk-version' ]; then
    if [ -n "${TEST_IOS_SDK_VERSION:-}" ]; then
        printf '%s\n' "$TEST_IOS_SDK_VERSION"
        exit 0
    fi
    exit 1
fi
if [ "$1" = 'simctl' ] && [ "$2" = 'list' ] && [ "$3" = '--json' ]; then
    cat <<'JSON'
{
  "runtimes": [
    {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-18-5", "name": "iOS 18.5", "version": "18.5", "isAvailable": true},
    {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-18-6", "name": "iOS 18.6", "version": "18.6", "isAvailable": true},
    {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-26-2", "name": "iOS 26.2", "version": "26.2", "isAvailable": true}
  ],
  "devicetypes": [
    {"identifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-16", "productFamily": "iPhone"}
  ],
  "devices": {
    "com.apple.CoreSimulator.SimRuntime.iOS-18-5": [
      {"udid": "UDID-IOS-18-5", "name": "iPhone 16", "state": "Shutdown", "isAvailable": true, "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-16"}
    ],
    "com.apple.CoreSimulator.SimRuntime.iOS-18-6": [
      {"udid": "UDID-IOS-18-6", "name": "iPhone 16", "state": "Shutdown", "isAvailable": true, "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-16"}
    ],
    "com.apple.CoreSimulator.SimRuntime.iOS-26-2": [
      {"udid": "UDID-IOS-26-2", "name": "iPhone 16", "state": "Shutdown", "isAvailable": true, "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-16"}
    ]
  }
}
JSON
    exit 0
fi
exit 2
SH
chmod +x "$sim_bin/xcrun"

selected_18=$(PATH="$sim_bin:$PATH" TEST_IOS_SDK_VERSION=18.5 python3 experiments/ios-simulator/discover.py)
[[ $selected_18 == $'UDID-IOS-18-5\tfalse' ]]
selected_26=$(PATH="$sim_bin:$PATH" TEST_IOS_SDK_VERSION=26.2 python3 experiments/ios-simulator/discover.py)
[[ $selected_26 == $'UDID-IOS-26-2\tfalse' ]]
selected_override=$(PATH="$sim_bin:$PATH" TEST_IOS_SDK_VERSION=18.5 POC_IOS_SIMULATOR_UDID=UDID-IOS-26-2 python3 experiments/ios-simulator/discover.py)
[[ $selected_override == $'UDID-IOS-26-2\tfalse' ]]
selected_nosdk=$(PATH="$sim_bin:$PATH" python3 experiments/ios-simulator/discover.py)
[[ $selected_nosdk == $'UDID-IOS-26-2\tfalse' ]]

# 2. Verify verify-release-candidate.py --apple-desktop accepts valid Apple XCFramework stages
#    and rejects missing x86_64 slices.
python3 - "$root" "$work/apple-stage" <<'PY'
import io
import json
from pathlib import Path
import plistlib
import subprocess
import sys
import tarfile
from zipfile import ZipFile

root = Path(sys.argv[1])
stage = Path(sys.argv[2])
notices = (root / "THIRD_PARTY_NOTICES.txt").read_bytes()
version = "0.1.0"

def write_tar(path: Path, entries: dict[str, bytes]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with tarfile.open(path, "w:gz") as tf:
        for name, data in entries.items():
            info = tarfile.TarInfo(name=name)
            info.size = len(data)
            tf.addfile(info, io.BytesIO(data))

def write_zip(path: Path, entries: dict[str, bytes]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with ZipFile(path, "w") as zf:
        for name, data in entries.items():
            zf.writestr(name, data)

for crate in ("openfood", "openfood-off", "openfood-usda", "openfood-core", "openfood-provider", "openfood-types"):
    toml = f'\n[package]\nname = "{crate}"\nversion = "{version}"\n'.encode("utf-8")
    write_tar(stage / "cargo" / f"{crate}-{version}.crate", {f"{crate}-{version}/Cargo.toml": toml})

for name, module in (
    ("openfood", "OpenFoodBridgeFFI"),
    ("openfood-off", "OpenFoodOffNative"),
    ("openfood-usda", "OpenFoodUsdaNative"),
):
    mod = name.replace("-", "_")
    write_tar(stage / "dart" / f"{mod}-{version}.tar.gz", {
        "./pubspec.yaml": f"name: {mod}\nversion: {version}\n".encode("utf-8"),
        "./THIRD_PARTY_NOTICES.txt": notices,
    })
    write_tar(stage / "javascript" / f"{name}-{version}.tgz", {
        "package/package.json": json.dumps({"name": name, "version": version}).encode("utf-8"),
        "package/THIRD_PARTY_NOTICES.txt": notices,
    })
    write_zip(stage / "python" / f"{mod}-{version}-cp310-cp310-macosx_13_0_x86_64.whl", {
        f"{mod}-{version}.dist-info/METADATA": f"Metadata-Version: 2.1\nName: {name}\nVersion: {version}\n".encode("utf-8"),
        f"{mod}-{version}.dist-info/licenses/THIRD_PARTY_NOTICES.txt": notices,
    })
    maven = f"{name}-jvm"
    (stage / "jvm").mkdir(parents=True, exist_ok=True)
    (stage / "jvm" / f"{maven}-{version}.pom").write_text(
        f'<project><artifactId>{maven}</artifactId><version>{version}</version></project>\n', encoding="utf-8"
    )
    for suffix in ("", "-javadoc", "-sources"):
        write_zip(stage / "jvm" / f"{maven}-{version}{suffix}.jar", {
            "META-INF/MANIFEST.MF": f"Manifest-Version: 1.0\nImplementation-Version: {version}\n".encode("utf-8"),
            f"META-INF/{name}/THIRD_PARTY_NOTICES.txt": notices,
        })
    plist = plistlib.dumps({
        "AvailableLibraries": [
            {"LibraryIdentifier": "macos-arm64_x86_64", "LibraryPath": f"{module}.framework",
             "SupportedArchitectures": ["arm64", "x86_64"], "SupportedPlatform": "macos"},
            {"LibraryIdentifier": "ios-arm64", "LibraryPath": f"{module}.framework",
             "SupportedArchitectures": ["arm64"], "SupportedPlatform": "ios"},
            {"LibraryIdentifier": "ios-arm64_x86_64-simulator", "LibraryPath": f"{module}.framework",
             "SupportedArchitectures": ["arm64", "x86_64"], "SupportedPlatform": "ios",
             "SupportedPlatformVariant": "simulator"},
        ]
    })
    write_tar(stage / "swift" / f"{name}-swift-{version}.tar.gz", {
        f"{name}/Package.swift": f'// swift-tools-version: 6.0\nlet package = Package(name: "{name}")\n'.encode("utf-8"),
        f"{name}/Native/{module}.xcframework/Info.plist": plist,
        f"{name}/THIRD_PARTY_NOTICES.txt": notices,
    })

for nuget in ("OpenFood", "OpenFood.Off", "OpenFood.Usda"):
    write_zip(stage / "dotnet" / f"{nuget}.{version}.nupkg", {
        f"{nuget}.nuspec": f'<package><metadata><id>{nuget}</id><version>{version}</version></metadata></package>'.encode("utf-8"),
        "licenses/THIRD_PARTY_NOTICES.txt": notices,
    })

verifier = [sys.executable, str(root / "scripts/package/verify-release-candidate.py"), version, str(stage), "--apple-desktop"]
result = subprocess.run(verifier, capture_output=True, text=True, check=False)
if result.returncode != 0 or "Verified 33 release candidate 0.1.0 artifacts" not in result.stdout:
    raise SystemExit(f"Expected --apple-desktop success: {result.stdout}{result.stderr}")
sums = (stage / "SHA256SUMS.txt").read_text(encoding="utf-8").splitlines()
if len(sums) != 33:
    raise SystemExit(f"Expected 33 checksums, found {len(sums)}")

# Drop x86_64 from openfood Swift macOS slice and confirm rejection.
bad_plist = plistlib.dumps({
    "AvailableLibraries": [
        {"LibraryIdentifier": "macos-arm64", "LibraryPath": "libopenfood_uniffi.a",
         "SupportedArchitectures": ["arm64"], "SupportedPlatform": "macos"},
        {"LibraryIdentifier": "ios-arm64", "LibraryPath": "libopenfood_uniffi.a",
         "SupportedArchitectures": ["arm64"], "SupportedPlatform": "ios"},
        {"LibraryIdentifier": "ios-arm64-simulator", "LibraryPath": "libopenfood_uniffi.a",
         "SupportedArchitectures": ["arm64"], "SupportedPlatform": "ios",
         "SupportedPlatformVariant": "simulator"},
    ]
})
write_tar(stage / "swift" / f"openfood-swift-{version}.tar.gz", {
    "openfood/Package.swift": b'// swift-tools-version: 6.0\nlet package = Package(name: "openfood")\n',
    "openfood/Native/OpenFoodBridgeFFI.xcframework/Info.plist": bad_plist,
    "openfood/THIRD_PARTY_NOTICES.txt": notices,
})
bad = subprocess.run(verifier, capture_output=True, text=True, check=False)
if bad.returncode == 0 or "unexpected XCFramework slices" not in bad.stderr:
    raise SystemExit(f"Expected missing x86_64 slice rejection: {bad.stdout}{bad.stderr}")
PY

# 3. Verify m12-diagnostics.py retains Apple desktop logs cleanly.
mkdir -p "$work/diag-src/desktop/logs"
printf 'phase\tevent\n' > "$work/diag-src/desktop/phase-timings.tsv"
printf 'Xcode 16.4\n' > "$work/diag-src/desktop/toolchains.txt"
printf 'validation line\n' > "$work/diag-src/desktop/validation.log"
printf 'swift packaging line\n' > "$work/diag-src/desktop/logs/swift-packaging.txt"
python3 scripts/test/m12-diagnostics.py "$work/diag-src" "$work/diag-out"
for expected in phase-timings.tsv toolchains.txt validation.log swift-packaging.txt M12-DIAGNOSTICS.json M12-DIAGNOSTIC-SHA256SUMS; do
    test -f "$work/diag-out/$expected"
done
if command -v sha256sum >/dev/null 2>&1; then
    (cd -- "$work/diag-out" && sha256sum --strict --check M12-DIAGNOSTIC-SHA256SUMS >/dev/null)
else
    (cd -- "$work/diag-out" && shasum -a 256 -c M12-DIAGNOSTIC-SHA256SUMS >/dev/null)
fi

# 4. Verify m12-apple-runner.sh rejects Rosetta translation immediately.
rosetta_bin="$work/rosetta-bin"
mkdir -p "$rosetta_bin"
for cmd in bash dirname git curl tar python3 node npm openssl unzip gzip readlink realpath; do
    ln -s -- "$(type -P -- "$cmd")" "$rosetta_bin/$cmd"
done
for stub in xcodebuild xcrun swiftc sw_vers brew shasum codesign lipo; do
    printf '#!/bin/sh\nexit 0\n' > "$rosetta_bin/$stub"
    chmod +x "$rosetta_bin/$stub"
done
cat > "$rosetta_bin/uname" <<'SH'
#!/bin/sh
if [ "$1" = '-s' ]; then printf 'Darwin\n'; else printf 'x86_64\n'; fi
SH
cat > "$rosetta_bin/sysctl" <<'SH'
#!/bin/sh
printf '1\n'
SH
chmod +x "$rosetta_bin/uname" "$rosetta_bin/sysctl"
if PATH="$rosetta_bin" GITHUB_ACTIONS=true RUNNER_ARCH=X64 GITHUB_SHA="$(git rev-parse HEAD)" \
    bash scripts/test/m12-apple-runner.sh desktop > "$work/rosetta.log" 2>&1; then
    printf '%s\n' 'm12-apple-runner.sh accepted Rosetta translation.' >&2
    exit 1
fi
grep -Fq 'Translated Rosetta execution cannot satisfy native macOS validation.' "$work/rosetta.log"

# 5. Verify compatibility TLS generator works without -addext (LibreSSL/macOS compatibility).
tls_dir="$work/tls"
mkdir -p "$tls_dir"
python3 - "$root" "$tls_dir" <<'PY'
import importlib.util
from pathlib import Path
import subprocess
import sys

root, tls_dir = Path(sys.argv[1]), Path(sys.argv[2])
server_py = (root / "tests/compatibility/server.py").read_text(encoding="utf-8")
if "-addext" in server_py:
    raise SystemExit("tests/compatibility/server.py must not use -addext (unsupported by macOS LibreSSL)")
spec = importlib.util.spec_from_file_location("compat_server", root / "tests/compatibility/server.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
cert_pem, key_pem, cert_der = mod.generate_tls_cert(tls_dir)
assert cert_pem.is_file() and key_pem.is_file() and cert_der.is_file()
ca_text = subprocess.check_output(["openssl", "x509", "-in", str(tls_dir / "ca.pem"), "-noout", "-text"], text=True)
assert "CA:TRUE" in ca_text and "Certificate Sign" in ca_text
srv_text = subprocess.check_output(["openssl", "x509", "-in", str(cert_pem), "-noout", "-text"], text=True)
assert "IP Address:127.0.0.1" in srv_text
subprocess.check_call(["openssl", "verify", "-CAfile", str(tls_dir / "ca.pem"), str(cert_pem)],
                      stdout=subprocess.DEVNULL)
PY

# 6. Verify release-benchmarks.sh links openfood-python with dynamic_lookup on macOS.
osx_bin="$work/osx-bench-bin"
mkdir -p "$osx_bin" "$work/osx-target"
cat > "$osx_bin/rustc" <<'SH'
#!/bin/sh
if [ "$*" = '--print host-tuple' ]; then printf 'x86_64-apple-darwin\n'; exit 0; fi
if [ "$*" = '--print sysroot' ]; then printf '/rustc-sysroot\n'; exit 0; fi
exit 1
SH
cat > "$osx_bin/cargo" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >> "$OPENFOOD_TEST_CARGO_LOG"
if [ "$1" = 'rustc' ]; then exit 74; fi
exit 0
SH
chmod +x "$osx_bin/rustc" "$osx_bin/cargo"
status=0
PATH="$osx_bin:$PATH" PYTHON="$work/mock-python" CARGO_TARGET_DIR="$work/osx-target" \
    OPENFOOD_TEST_CARGO_LOG="$work/osx-cargo.log" \
    bash scripts/test/release-benchmarks.sh >/dev/null 2>&1 || status=$?
test "$status" -eq 74
! grep -Fq -- '-p openfood-python' <(head -n 1 "$work/osx-cargo.log")
grep -Fq -- 'rustc --locked --release -p openfood-python -- -C link-arg=-undefined -C link-arg=dynamic_lookup' "$work/osx-cargo.log"

# 7. Verify m12-swift-ios-project.py generates deterministic minimal Xcode projects and shared schemes
#    for all four simulator consumer configurations (core, off, usda, both).
python3 - "$root" "$work/xcodegen" <<'PY'
from pathlib import Path
import subprocess
import sys
from xml.etree import ElementTree as ET

root, out_root = Path(sys.argv[1]), Path(sys.argv[2])
expected_packages = {
    "core": [("../openfood", "OpenFood")],
    "off": [("../openfood", "OpenFood"), ("../openfood-off", "OpenFoodOff")],
    "usda": [("../openfood", "OpenFood"), ("../openfood-usda", "OpenFoodUsda")],
    "both": [("../openfood", "OpenFood"), ("../openfood-off", "OpenFoodOff"), ("../openfood-usda", "OpenFoodUsda")],
}
for mode, pairs in expected_packages.items():
    consumer = out_root / mode
    consumer.mkdir(parents=True)
    proc = subprocess.run(
        [sys.executable, str(root / "scripts/test/m12-swift-ios-project.py"), str(consumer), mode],
        capture_output=True, text=True, check=True,
    )
    xcodeproj = Path(proc.stdout.strip())
    pbx = (xcodeproj / "project.pbxproj").read_text(encoding="utf-8")
    scheme_path = xcodeproj / "xcshareddata" / "xcschemes" / "OpenFoodSimulatorFixture.xcscheme"
    scheme = ET.fromstring(scheme_path.read_text(encoding="utf-8"))
    for rel, prod in pairs:
        assert f'relativePath = "{rel}";' in pbx, f"{mode}: missing {rel}"
        assert f"productName = {prod};" in pbx, f"{mode}: missing {prod}"
    for absent in (("../openfood-off", "OpenFoodOff"), ("../openfood-usda", "OpenFoodUsda")):
        if absent not in pairs:
            assert f'relativePath = "{absent[0]}";' not in pbx, f"{mode}: unexpected {absent[0]}"
    assert "IPHONEOS_DEPLOYMENT_TARGET = 16.0;" in pbx
    assert "SWIFT_VERSION = 6.0;" in pbx
    assert "CODE_SIGNING_ALLOWED = NO;" in pbx
    assert '"-parse-as-library"' in pbx
    assert 'productType = "com.apple.product-type.tool";' in pbx
    refs = scheme.findall(".//BuildableReference")
    assert len(refs) >= 3
    for ref in refs:
        assert ref.attrib["BlueprintIdentifier"] == "0F0000010000000000000010"
        assert ref.attrib["BuildableName"] == "OpenFoodSimulatorFixture"
        assert ref.attrib["BlueprintName"] == "OpenFoodSimulatorFixture"
        assert ref.attrib["ReferencedContainer"] == "container:OpenFoodSimulatorConsumer.xcodeproj"
PY

# 8. Verify m12-swift-ios.sh end-to-end with mocked Xcode/simctl (local Linux verification;
#    actual Xcode build/simctl execution remains verified on macOS).
sim_archives="$work/sim-archives"
mkdir -p "$sim_archives"
python3 - "$sim_archives" <<'PY'
import io
from pathlib import Path
import plistlib
import sys
import tarfile

out = Path(sys.argv[1])
for name, module in (("openfood", "OpenFoodBridgeFFI"), ("openfood-off", "OpenFoodOffNative"), ("openfood-usda", "OpenFoodUsdaNative")):
    plist = plistlib.dumps({
        "AvailableLibraries": [{
            "LibraryIdentifier": "ios-arm64_x86_64-simulator",
            "LibraryPath": f"{module}.framework",
            "SupportedArchitectures": ["arm64", "x86_64"],
            "SupportedPlatform": "ios",
            "SupportedPlatformVariant": "simulator",
        }]
    })
    with tarfile.open(out / f"{name}-swift-0.1.0.tar.gz", "w:gz") as tf:
        for rel, data in (
            (f"{name}/Package.swift", b"// swift-tools-version: 6.0\n"),
            (f"{name}/Native/{module}.xcframework/Info.plist", plist),
            (f"{name}/Native/{module}.xcframework/ios-arm64_x86_64-simulator/{module}.framework/{module}", b"stub"),
        ):
            info = tarfile.TarInfo(name=rel)
            info.size = len(data)
            tf.addfile(info, io.BytesIO(data))
PY

mock_xcode_bin="$work/mock-xcode-bin"
mkdir -p "$mock_xcode_bin"
for cmd in basename bash cat chmod cp dirname grep gzip mkdir mktemp python3 rm sleep tar tee touch tr; do
    ln -s -- "$(type -P -- "$cmd")" "$mock_xcode_bin/$cmd"
done
cat > "$mock_xcode_bin/uname" <<'SH'
#!/bin/sh
if [ "$1" = '-s' ]; then printf 'Darwin\n'; else printf 'x86_64\n'; fi
SH
cat > "$mock_xcode_bin/codesign" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$mock_xcode_bin/xcodebuild" <<'SH'
#!/bin/sh
if [ "$3" = '-list' ]; then
    printf 'Resolve Package Graph\nResolved source packages:\n  openfood: ../openfood\n'
    if [ "${MOCK_MISSING_SCHEME:-0}" = '1' ]; then
        printf '{"project":{"schemes":["WrongScheme"]}}\n'
    else
        printf '{"project":{"schemes":["OpenFoodSimulatorFixture"]}}\n'
    fi
    exit 0
fi
derived=''
has_only_active=0
has_archs=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        -derivedDataPath) derived=$2; shift 2; continue ;;
        ONLY_ACTIVE_ARCH=YES) has_only_active=1 ;;
        ARCHS=x86_64) has_archs=1 ;;
    esac
    shift
done
if [ "$has_only_active" != 1 ] || [ "$has_archs" != 1 ]; then
    printf 'Missing ONLY_ACTIVE_ARCH=YES ARCHS=x86_64\n' >&2
    exit 3
fi
mkdir -p "$derived/Build/Products/Release-iphonesimulator"
exe="$derived/Build/Products/Release-iphonesimulator/OpenFoodSimulatorFixture"
printf '#!/bin/sh\nexit 0\n' > "$exe"
chmod +x "$exe"
exit 0
SH
cat > "$mock_xcode_bin/xcrun" <<'SH'
#!/bin/sh
if [ "$1" = '--sdk' ]; then printf '18.5\n'; exit 0; fi
if [ "$1" = 'lipo' ] && [ "$2" = '-archs' ]; then
    printf '%s\n' "${MOCK_LIPO_ARCH:-x86_64}"
    exit 0
fi
if [ "$1" = 'vtool' ] && [ "$2" = '-show-build' ]; then
    printf '      cmd LC_BUILD_VERSION\n platform %s\n    minos %s\n' "${MOCK_VTOOL_PLATFORM:-IOSSIMULATOR}" "${MOCK_VTOOL_MINOS:-16.0}"
    exit 0
fi
if [ "$1" = 'simctl' ] && [ "$2" = 'list' ]; then
    cat <<'JSON'
{
  "runtimes": [{"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-18-5", "name": "iOS 18.5", "version": "18.5", "isAvailable": true}],
  "devicetypes": [{"identifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-16", "productFamily": "iPhone"}],
  "devices": {"com.apple.CoreSimulator.SimRuntime.iOS-18-5": [{"udid": "UDID-IOS-18-5", "name": "iPhone 16", "state": "Booted", "isAvailable": true, "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-16"}]}
}
JSON
    exit 0
fi
if [ "$1" = 'simctl' ] && [ "$2" = 'bootstatus' ]; then exit 0; fi
if [ "$1" = 'simctl' ] && [ "$2" = 'spawn' ]; then
    mode=$(basename -- "$(dirname -- "$(dirname -- "$(dirname -- "$(dirname -- "$(dirname -- "$4")")")")")")
    case "$mode" in
        core) printf 'PASS OpenFood typed Swift client and custom provider\n' ;;
        off) printf 'PASS SwiftPM installed providers off\n' ;;
        usda) printf 'PASS SwiftPM installed providers usda\n' ;;
        both) printf 'PASS SwiftPM installed providers off,usda\n' ;;
        *) exit 2 ;;
    esac
    exit 0
fi
exit 2
SH
chmod +x "$mock_xcode_bin/uname" "$mock_xcode_bin/codesign" "$mock_xcode_bin/xcodebuild" "$mock_xcode_bin/xcrun"

PATH="$mock_xcode_bin" OPENFOOD_SIMULATOR_CONSUMER_PATH="$mock_xcode_bin" \
    bash scripts/test/m12-swift-ios.sh "$sim_archives" > "$work/sim-pass.log" 2>&1
grep -Fxq 'PASS OpenFood typed Swift client and custom provider' "$work/sim-pass.log"
grep -Fxq 'PASS SwiftPM installed providers off' "$work/sim-pass.log"
grep -Fxq 'PASS SwiftPM installed providers usda' "$work/sim-pass.log"
grep -Fxq 'PASS SwiftPM installed providers off,usda' "$work/sim-pass.log"

if PATH="$mock_xcode_bin" OPENFOOD_SIMULATOR_CONSUMER_PATH="$mock_xcode_bin" MOCK_MISSING_SCHEME=1 \
    bash scripts/test/m12-swift-ios.sh "$sim_archives" > "$work/sim-noscheme.log" 2>&1; then
    printf '%s\n' 'm12-swift-ios.sh accepted a missing scheme.' >&2; exit 1
fi
grep -Fq 'Expected shared scheme OpenFoodSimulatorFixture' "$work/sim-noscheme.log"

if PATH="$mock_xcode_bin" OPENFOOD_SIMULATOR_CONSUMER_PATH="$mock_xcode_bin" MOCK_LIPO_ARCH=arm64 \
    bash scripts/test/m12-swift-ios.sh "$sim_archives" > "$work/sim-badarch.log" 2>&1; then
    printf '%s\n' 'm12-swift-ios.sh accepted wrong binary architecture.' >&2; exit 1
fi
grep -Fq 'Expected x86_64 simulator binary, found arm64' "$work/sim-badarch.log"

if PATH="$mock_xcode_bin" OPENFOOD_SIMULATOR_CONSUMER_PATH="$mock_xcode_bin" MOCK_VTOOL_MINOS=17.0 \
    bash scripts/test/m12-swift-ios.sh "$sim_archives" > "$work/sim-badminos.log" 2>&1; then
    printf '%s\n' 'm12-swift-ios.sh accepted wrong minos version.' >&2; exit 1
fi
grep -Fq 'minimum iOS deployment target 16.0' "$work/sim-badminos.log"

# 9. Verify scripts/package/swift.sh reuses host macOS release build instead of cross-compiling host triplet twice.
swift_mock="$work/swift-mock-bin"
mkdir -p "$swift_mock" "$work/swift-target/release" "$work/swift-target/debug"
for cmd in bash cat cp dirname mkdir mktemp printf rm tar touch tr; do
    ln -s -- "$(type -P -- "$cmd")" "$swift_mock/$cmd"
done
cat > "$swift_mock/uname" <<'SH'
#!/bin/sh
printf 'Darwin\n'
SH
cat > "$swift_mock/rustc" <<'SH'
#!/bin/sh
if [ "$*" = '--print host-tuple' ]; then printf 'x86_64-apple-darwin\n'; exit 0; fi
if [ "$*" = '--print sysroot' ]; then printf '/rustc-sysroot\n'; exit 0; fi
exit 1
SH
cat > "$swift_mock/cargo" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >> "$OPENFOOD_SWIFT_CARGO_LOG"
target="${CARGO_TARGET_DIR:?}"
mkdir -p "$target/release" "$target/debug"
touch "$target/release/libopenfood_uniffi.dylib" "$target/release/libopenfood_uniffi.a" \
    "$target/release/libopenfood_off_native.dylib" "$target/release/libopenfood_usda_native.dylib"
prev=''
for arg in "$@"; do
    if [ "$prev" = '--target' ]; then
        mkdir -p "$target/$arg/release"
        touch "$target/$arg/release/libopenfood_uniffi.a" \
            "$target/$arg/release/libopenfood_off_native.dylib" \
            "$target/$arg/release/libopenfood_usda_native.dylib"
    fi
    prev=$arg
done
exit 0
SH
cat > "$swift_mock/openfood-bindgen" <<'SH'
#!/bin/sh
out=''
while [ "$#" -gt 0 ]; do
    if [ "$1" = '--out-dir' ]; then out=$2; shift 2; continue; fi
    shift
done
mkdir -p "$out"
touch "$out/OpenFoodBridge.swift" "$out/OpenFoodBridgeFFI.h" "$out/OpenFoodBridgeFFI.modulemap"
exit 0
SH
cat > "$swift_mock/xcrun" <<'SH'
#!/bin/sh
if [ "$1" = '--sdk' ]; then printf '/mock-sdk\n'; exit 0; fi
if [ "$1" = 'lipo' ]; then
    while [ "$#" -gt 0 ]; do
        if [ "$1" = '-output' ]; then touch "$2"; exit 0; fi
        shift
    done
fi
exit 0
SH
cat > "$swift_mock/xcodebuild" <<'SH'
#!/bin/sh
exit 78
SH
chmod +x "$swift_mock/uname" "$swift_mock/rustc" "$swift_mock/cargo" "$swift_mock/openfood-bindgen" "$swift_mock/xcrun" "$swift_mock/xcodebuild"
status=0
PATH="$swift_mock" CARGO_TARGET_DIR="$work/swift-target" \
    OPENFOOD_M12_BINDGEN="$swift_mock/openfood-bindgen" \
    OPENFOOD_SWIFT_CLEAN_TARGETS=1 \
    OPENFOOD_SWIFT_CARGO_LOG="$work/swift-cargo.log" \
    bash scripts/package/swift.sh "$work/swift-out" >/dev/null 2>&1 || status=$?
test "$status" -eq 78
grep -Fq -- 'rustc --locked --release -p openfood-off-native -- -C link-arg=-Wl,-headerpad_max_install_names' "$work/swift-cargo.log"
grep -Fq -- 'rustc --locked --release -p openfood-usda-native -- -C link-arg=-Wl,-headerpad_max_install_names' "$work/swift-cargo.log"
! grep -Fq -- '--target x86_64-apple-darwin' "$work/swift-cargo.log"
for cross in aarch64-apple-darwin aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios; do
    grep -Fq -- "--target $cross" "$work/swift-cargo.log"
    test ! -d "$work/swift-target/$cross"
done

# 10. Verify dart-packages.sh exposes macOS codesign inside its isolated Rust-free consumer PATH
#     for AOT bundles (dart build cli).
dart_mock="$work/dart-mock-bin"
dart_archives="$work/dart-archives"
mkdir -p "$dart_mock" "$dart_archives"
for cmd in bash cat chmod cp dirname grep gzip ln mkdir mktemp mv printf python3 rm sed sleep tar tr; do
    ln -s -- "$(type -P -- "$cmd")" "$dart_mock/$cmd"
done
python3 - "$root" "$dart_archives" <<'PY'
import io
from pathlib import Path
import sys
import tarfile

root, out = Path(sys.argv[1]), Path(sys.argv[2])
notices = (root / "THIRD_PARTY_NOTICES.txt").read_bytes()
for name, lib in (
    ("openfood", "libopenfood_dart_bridge.dylib"),
    ("openfood_off", "libopenfood_off_native.dylib"),
    ("openfood_usda", "libopenfood_usda_native.dylib"),
):
    pubspec = (root / "packages/dart" / name / "pubspec.yaml").read_text(encoding="utf-8")
    version = next(line.split(": ")[1] for line in pubspec.splitlines() if line.startswith("version: "))
    with tarfile.open(out / f"{name}-{version}.tar.gz", "w:gz") as tf:
        for rel, data in (
            ("./LICENSE", b"MIT\n"),
            ("./CHANGELOG.md", version.encode("utf-8")),
            ("./THIRD_PARTY_NOTICES.txt", notices),
            ("./LICENSE-APACHE", b"Apache-2.0\n"),
            ("./LICENSE-MIT", b"MIT\n"),
            ("./pubspec.yaml", f"name: {name}\nversion: {version}\n".encode("utf-8")),
            (f"./lib/src/native/macos_x64/{lib}", b"stub"),
        ):
            info = tarfile.TarInfo(name=rel)
            info.size = len(data)
            tf.addfile(info, io.BytesIO(data))
PY
cat > "$dart_mock/rustc" <<'SH'
#!/bin/sh
if [ "$*" = '--print host-tuple' ]; then printf 'x86_64-apple-darwin\n'; exit 0; fi
exit 1
SH
cat > "$dart_mock/cargo" <<'SH'
#!/bin/sh
printf 'openfood-dart-bridge v0.1.0\n'
exit 0
SH
cat > "$dart_mock/codesign" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >> "$OPENFOOD_TEST_CODESIGN_LOG"
exit 0
SH
mkdir_bin=$(type -P mkdir)
cat > "$dart_mock/dart" <<SH
#!/bin/sh
if [ "\$1" = 'pub' ] && [ "\$2" = 'get' ]; then
    "$mkdir_bin" -p .dart_tool
    printf '{"configVersion":2,"packages":[{"name":"openfood","rootUri":"../staging/openfood"}]}\n' > .dart_tool/package_config.json
    if [ -n "\${PUB_HOSTED_URL:-}" ]; then
        for pkg in openfood openfood_off openfood_usda; do
            "\$HOST_PYTHON" - "\$PUB_HOSTED_URL/archive/\$pkg" <<'PY' >/dev/null 2>&1 || true
import sys, urllib.request
urllib.request.urlopen(sys.argv[1]).read()
PY
        done
    fi
    exit 0
fi
if [ "\$1" = 'pub' ] && [ "\$2" = 'deps' ]; then
    printf '{"packages":[{"name":"openfood","directDependencies":[]}]}\n'
    exit 0
fi
if [ "\$1" = 'run' ]; then
    exit 0
fi
if [ "\$1" = 'build' ] && [ "\$2" = 'cli' ]; then
    for forbidden in cargo rustc rustup; do
        if command -v "\$forbidden" >/dev/null 2>&1; then
            printf 'Forbidden Rust tool on AOT PATH: %s\n' "\$forbidden" >&2
            exit 1
        fi
    done
    "$mkdir_bin" -p "\$4/bundle/bin"
    out=\$4/bundle/bin/main
    "$mkdir_bin" -p "\$PUB_CACHE"
    printf '#!/bin/sh\nexit 0\n' > "\$out"
    chmod +x "\$out"
    codesign -o linker-signed -f -s - "\$out"
    exit 0
fi
printf '%s\n' "\$0"
exit 0
SH
for tool in install_name_tool otool; do
    printf '#!/bin/sh\nexit 0\n' > "$dart_mock/$tool"
    chmod +x "$dart_mock/$tool"
done
chmod +x "$dart_mock/rustc" "$dart_mock/cargo" "$dart_mock/codesign" "$dart_mock/dart"
PATH="$dart_mock" DART="$dart_mock/dart" HOST_PYTHON="$(type -P python3)" \
    OPENFOOD_TEST_CODESIGN_LOG="$work/dart-codesign.log" \
    bash scripts/test/dart-packages.sh --archives "$dart_archives" > "$work/dart-aot.log" 2>&1 \
    || { cat "$work/dart-aot.log" >&2; exit 1; }
grep -Fxq 'PASS relocated Dart AOT bundle with libraries from build hooks' "$work/dart-aot.log"
grep -Fq -- '-o linker-signed -f -s -' "$work/dart-codesign.log"

# 11. Verify compatibility.sh defaults to release profile on Darwin, isolates test-CA builds
#     from CARGO_TARGET_DIR, sets @rpath/libOpenFoodBridge.dylib install name, and checks Mach-O arch.
compat_mock="$work/compat-mock-bin"
mkdir -p "$compat_mock"
for cmd in bash cat chmod cp dirname grep kill ln mkdir mktemp openssl printf python3 rm sleep tail tr; do
    ln -s -- "$(type -P -- "$cmd")" "$compat_mock/$cmd"
done
cat > "$compat_mock/uname" <<'SH'
#!/bin/sh
if [ "$1" = '-s' ]; then printf 'Darwin\n'; else printf 'x86_64\n'; fi
SH
cat > "$compat_mock/rustc" <<'SH'
#!/bin/sh
if [ "$*" = '--print host-tuple' ]; then printf 'x86_64-apple-darwin\n'; exit 0; fi
exit 1
SH
cat > "$compat_mock/cargo" <<'SH'
#!/bin/sh
printf 'CARGO_TARGET_DIR=%s RUSTFLAGS=%s ARGS=%s\n' "${CARGO_TARGET_DIR:-}" "${RUSTFLAGS:-}" "$*" >> "$OPENFOOD_COMPAT_CARGO_LOG"
profile=debug
for arg in "$@"; do
    if [ "$arg" = '--release' ]; then profile=release; fi
done
mkdir -p "$CARGO_TARGET_DIR/$profile"
touch "$CARGO_TARGET_DIR/$profile/libopenfood_uniffi.dylib" \
    "$CARGO_TARGET_DIR/$profile/libopenfood_off_native.dylib" \
    "$CARGO_TARGET_DIR/$profile/libopenfood_usda_native.dylib"
exit 0
SH
cat > "$compat_mock/openfood-bindgen" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >> "$OPENFOOD_COMPAT_BINDGEN_LOG"
out=''
while [ "$#" -gt 0 ]; do
    if [ "$1" = '--out-dir' ]; then out=$2; shift 2; continue; fi
    shift
done
mkdir -p "$out"
touch "$out/OpenFoodBridge.swift" "$out/OpenFoodBridgeFFI.h" "$out/OpenFoodBridgeFFI.modulemap"
exit 0
SH
cat > "$compat_mock/swiftc" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >> "$OPENFOOD_COMPAT_SWIFTC_LOG"
out=''
while [ "$#" -gt 0 ]; do
    if [ "$1" = '-o' ]; then out=$2; shift 2; continue; fi
    shift
done
if [ -n "$out" ]; then
    printf '#!/bin/sh\nprintf "PASS Swift compatibility runner\\n"\n' > "$out"
    chmod +x "$out"
fi
exit 0
SH
cat > "$compat_mock/xcrun" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >> "$OPENFOOD_COMPAT_XCRUN_LOG"
if [ "$1" = 'otool' ] && [ "$2" = '-D' ]; then
    printf '%s:\n%s\n' "$3" "${MOCK_OTOOL_ID:-@rpath/libOpenFoodBridge.dylib}"
    exit 0
fi
if [ "$1" = 'lipo' ] && [ "$2" = '-archs' ]; then
    printf '%s\n' "${MOCK_LIPO_ARCH:-x86_64}"
    exit 0
fi
exit 2
SH
chmod +x "$compat_mock/uname" "$compat_mock/rustc" "$compat_mock/cargo" \
    "$compat_mock/openfood-bindgen" "$compat_mock/swiftc" "$compat_mock/xcrun"

compat_target_dir="$work/compat-isolated-target"
prod_target_dir="$work/compat-prod-target"
PATH="$compat_mock" HOST_PYTHON="$compat_mock/python3" SWIFTC="$compat_mock/swiftc" \
    OPENFOOD_COMPAT_PROFILE= \
    CARGO_TARGET_DIR="$prod_target_dir" \
    OPENFOOD_COMPAT_TARGET_DIR="$compat_target_dir" \
    OPENFOOD_M12_BINDGEN="$compat_mock/openfood-bindgen" \
    OPENFOOD_COMPAT_CARGO_LOG="$work/compat-cargo.log" \
    OPENFOOD_COMPAT_BINDGEN_LOG="$work/compat-bindgen.log" \
    OPENFOOD_COMPAT_SWIFTC_LOG="$work/compat-swiftc.log" \
    OPENFOOD_COMPAT_XCRUN_LOG="$work/compat-xcrun.log" \
    bash scripts/test/compatibility.sh swift > "$work/compat-darwin.log" 2>&1 \
    || { cat "$work/compat-darwin.log" >&2; exit 1; }
grep -Fxq 'PASS Swift compatibility runner' "$work/compat-darwin.log"
test ! -e "$prod_target_dir"
grep -Fq -- "CARGO_TARGET_DIR=$compat_target_dir " "$work/compat-cargo.log"
grep -Fq -- '--cfg openfood_internal_test_tls_roots' "$work/compat-cargo.log"
grep -Fq -- 'build --locked --release -p openfood-uniffi -p openfood-off-native -p openfood-usda-native' "$work/compat-cargo.log"
grep -Fq -- "generate $compat_target_dir/release/libopenfood_uniffi.dylib --language swift" "$work/compat-bindgen.log"
grep -Fq -- "-L $compat_target_dir/release -lopenfood_uniffi -Xlinker -rpath -Xlinker $compat_target_dir/release -Xlinker -install_name -Xlinker @rpath/libOpenFoodBridge.dylib" "$work/compat-swiftc.log"
grep -Fq -- 'otool -D ' "$work/compat-xcrun.log"
test "$(grep -c -- '^lipo -archs ' "$work/compat-xcrun.log")" -eq 5

if PATH="$compat_mock" HOST_PYTHON="$compat_mock/python3" SWIFTC="$compat_mock/swiftc" \
    OPENFOOD_COMPAT_PROFILE= \
    CARGO_TARGET_DIR="$prod_target_dir" \
    OPENFOOD_COMPAT_TARGET_DIR="$compat_target_dir" \
    OPENFOOD_M12_BINDGEN="$compat_mock/openfood-bindgen" \
    OPENFOOD_COMPAT_CARGO_LOG="$work/compat-cargo-badid.log" \
    OPENFOOD_COMPAT_BINDGEN_LOG="$work/compat-bindgen-badid.log" \
    OPENFOOD_COMPAT_SWIFTC_LOG="$work/compat-swiftc-badid.log" \
    OPENFOOD_COMPAT_XCRUN_LOG="$work/compat-xcrun-badid.log" \
    MOCK_OTOOL_ID='libOpenFoodBridge.dylib' \
    bash scripts/test/compatibility.sh swift > "$work/compat-badid.log" 2>&1; then
    printf '%s\n' 'compatibility.sh accepted wrong Darwin install name.' >&2; exit 1
fi
grep -Fq 'Unexpected libOpenFoodBridge install name: libOpenFoodBridge.dylib' "$work/compat-badid.log"

if PATH="$compat_mock" HOST_PYTHON="$compat_mock/python3" SWIFTC="$compat_mock/swiftc" \
    OPENFOOD_COMPAT_PROFILE= \
    CARGO_TARGET_DIR="$prod_target_dir" \
    OPENFOOD_COMPAT_TARGET_DIR="$compat_target_dir" \
    OPENFOOD_M12_BINDGEN="$compat_mock/openfood-bindgen" \
    OPENFOOD_COMPAT_CARGO_LOG="$work/compat-cargo-badarch.log" \
    OPENFOOD_COMPAT_BINDGEN_LOG="$work/compat-bindgen-badarch.log" \
    OPENFOOD_COMPAT_SWIFTC_LOG="$work/compat-swiftc-badarch.log" \
    OPENFOOD_COMPAT_XCRUN_LOG="$work/compat-xcrun-badarch.log" \
    MOCK_LIPO_ARCH='arm64' \
    bash scripts/test/compatibility.sh swift > "$work/compat-badarch.log" 2>&1; then
    printf '%s\n' 'compatibility.sh accepted mismatched Darwin Mach-O architecture.' >&2; exit 1
fi
grep -Fq 'Expected x86_64 Mach-O binary' "$work/compat-badarch.log"

status=0
PATH="$compat_mock" CARGO_TARGET_DIR= OPENFOOD_COMPAT_PROFILE=bogus \
    bash scripts/test/compatibility.sh swift > "$work/compat-bogus.log" 2>&1 || status=$?
test "$status" -eq 2
grep -Fq 'Unknown compatibility profile: bogus' "$work/compat-bogus.log"

status=0
PATH="$compat_mock" CARGO_TARGET_DIR="$compat_target_dir/" OPENFOOD_COMPAT_TARGET_DIR="$compat_target_dir" \
    bash scripts/test/compatibility.sh swift > "$work/compat-collide.log" 2>&1 || status=$?
test "$status" -eq 2
grep -Fq 'Compatibility target directory must remain isolated from CARGO_TARGET_DIR.' "$work/compat-collide.log"

# 12. Verify codemagic.yaml collects a single sealed evidence archive + SHA-256 sidecar per batch
#     (preventing Codemagic from splitting .jar/.whl files out of the retrieved evidence) and that
#     the sealed archive layout preserves .jar/.whl files through round-trip m12-evidence.py verify.
python3 - "$root" "$work/codemagic-seal" <<'PY'
from argparse import Namespace
import contextlib
import hashlib
import importlib.util
import io
from pathlib import Path
import sys
import tarfile
from unittest.mock import patch
import yaml

root, seal_work = Path(sys.argv[1]), Path(sys.argv[2])
config = yaml.safe_load((root / "codemagic.yaml").read_text(encoding="utf-8"))
workflows = config.get("workflows", {})
expected = {
    "m12-macos-arm64": ("desktop", 100),
    "m12-ios-simulator": ("simulator", 95),
    "m12-safari": ("safari", 45),
}
if set(workflows) != set(expected):
    raise SystemExit(f"Unexpected Codemagic workflows: {sorted(workflows)}")
for wf_id, (batch, duration) in expected.items():
    wf = workflows[wf_id]
    if wf.get("instance_type") != "mac_mini_m2":
        raise SystemExit(f"{wf_id}: unexpected instance_type {wf.get('instance_type')!r}")
    if wf.get("max_build_duration") != duration:
        raise SystemExit(f"{wf_id}: unexpected max_build_duration {wf.get('max_build_duration')!r}")
    for forbidden in ("triggering", "publishing", "integrations"):
        if forbidden in wf:
            raise SystemExit(f"{wf_id}: forbidden section {forbidden}")
    artifacts = wf.get("artifacts")
    want_artifacts = [
        f"target/m12-evidence/m12-apple-{batch}-*.tar.gz",
        f"target/m12-evidence/m12-apple-{batch}-*.tar.gz.sha256",
        f"target/m12-diagnostics/m12-diagnostics-{batch}-*.tar.gz",
        f"target/m12-diagnostics/m12-diagnostics-{batch}-*.tar.gz.sha256",
    ]
    if artifacts != want_artifacts:
        raise SystemExit(f"{wf_id}: expected single sealed archive artifacts {want_artifacts}, found {artifacts}")

# Simulate sealing a Codemagic stage containing .jar and .whl files into one .tar.gz + .sha256.
spec = importlib.util.spec_from_file_location("m12_evidence", root / "scripts/test/m12-evidence.py")
evidence = importlib.util.module_from_spec(spec)
spec.loader.exec_module(evidence)

mock_root = seal_work / "repo"
mock_root.mkdir(parents=True)
(mock_root / "Cargo.lock").write_text("fixture-lock\n", encoding="utf-8")
stage_parent = seal_work / "m12-evidence"
stage = stage_parent / "desktop"
(stage / "packages" / "jvm").mkdir(parents=True)
(stage / "packages" / "python").mkdir(parents=True)
(stage / "packages" / "jvm" / "openfood-jvm-0.1.0.jar").write_bytes(b"PK\x03\x04jar")
(stage / "packages" / "python" / "openfood-0.1.0-cp310-cp310-macosx_13_0_arm64.whl").write_bytes(b"PK\x03\x04whl")
(stage / "validation.log").write_text("PASS\n", encoding="utf-8")

candidate = "1" * 40
revision = "2" * 40
record_args = Namespace(
    stage=stage, candidate=candidate, revision=revision,
    channel="Codemagic", target="apple-desktop-arm64", toolchain=["Xcode 26.6"],
)
with (patch.object(evidence, "ROOT", mock_root),
      patch.object(evidence, "git", side_effect=[revision, ""]),
      patch.object(evidence, "check_candidate"), contextlib.redirect_stdout(io.StringIO())):
    evidence.record(record_args)

bundle_name = f"m12-apple-desktop-arm64-{revision}.tar.gz"
bundle_path = stage_parent / bundle_name
with tarfile.open(bundle_path, "w:gz") as tf:
    tf.add(stage, arcname="desktop")
digest = hashlib.sha256(bundle_path.read_bytes()).hexdigest()
sidecar = stage_parent / f"{bundle_name}.sha256"
sidecar.write_text(f"{digest}  {bundle_name}\n", encoding="utf-8")

# Verify checksum sidecar, extract to a clean directory, and run m12-evidence.py verify.
recorded_digest, recorded_name = sidecar.read_text(encoding="utf-8").strip().split("  ", 1)
if recorded_name != bundle_name or recorded_digest != hashlib.sha256(bundle_path.read_bytes()).hexdigest():
    raise SystemExit("Codemagic archive sidecar digest mismatch")
extract_dir = seal_work / "extracted"
extract_dir.mkdir()
with tarfile.open(bundle_path, "r:gz") as tf:
    if hasattr(tarfile, "data_filter"):
        tf.extractall(extract_dir, filter="data")
    else:
        tf.extractall(extract_dir)
verify_args = Namespace(
    stage=extract_dir / "desktop", candidate=candidate, revision=revision,
    channel="Codemagic", target="apple-desktop-arm64",
)
with contextlib.redirect_stdout(io.StringIO()):
    evidence.verify(verify_args)
PY

# 13. Verify Safari WebDriver preflight captures macOS environment diagnostics, runs
#     genuine safaridriver --preflight, and fails fast before JS/Dart SDK compilation.
safari_mock="$work/safari-mock-bin"
safari_diag="$work/safari-diag"
mkdir -p "$safari_mock" "$safari_diag"
for cmd in bash cat chmod dirname grep id mkdir mktemp printf python3 rm sleep tee tr; do
    ln -s -- "$(type -P -- "$cmd")" "$safari_mock/$cmd"
done
cat > "$safari_mock/uname" <<'SH'
#!/bin/sh
if [ "$1" = '-s' ]; then printf 'Darwin\n'; else printf 'arm64\n'; fi
SH
cat > "$safari_mock/sw_vers" <<'SH'
#!/bin/sh
printf 'ProductName:\tmacOS\nProductVersion:\t26.5.1\n'
SH
cat > "$safari_mock/launchctl" <<'SH'
#!/bin/sh
printf 'Aqua\n'
SH
cat > "$safari_mock/stat" <<'SH'
#!/bin/sh
printf 'builder\n'
SH
cat > "$safari_mock/ps" <<'SH'
#!/bin/sh
printf '  100 _windowserver /System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer\n'
SH
cat > "$safari_mock/pkill" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$safari_mock/sudo" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >> "$OPENFOOD_TEST_SAFARI_SUDO_LOG"
exit 0
SH
cat > "$safari_mock/defaults" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$safari_mock/safaridriver" <<'PY'
#!/usr/bin/env python3
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
import sys
from urllib.request import Request, urlopen

if len(sys.argv) >= 2 and sys.argv[1] == '--version':
    print('Included with Safari 26.5 (21626.1.1)')
    raise SystemExit(0)
if os.environ.get('MOCK_SAFARI_PREFLIGHT_FAIL') == '1':
    sys.stderr.write('mock safaridriver: GUI session unavailable\n')
    sys.stderr.flush()
    raise SystemExit(1)

class Driver(BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        pass
    def respond(self, value):
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.end_headers()
        self.wfile.write(json.dumps({'value': value}).encode())
    def do_GET(self):
        self.respond({'ready': True})
    def do_POST(self):
        data = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        if self.path == '/session':
            self.respond({'sessionId': 'preflight', 'capabilities': {'browserVersion': '26.5'}})
        elif self.path == '/session/preflight/url':
            req = Request(data['url'] + 'verification', data=b'PASS Safari WebDriver preflight')
            with urlopen(req) as resp:
                assert resp.status == 204
            self.respond(None)
    def do_DELETE(self):
        self.respond(None)

HTTPServer(('127.0.0.1', int(sys.argv[2])), Driver).serve_forever()
PY
chmod +x "$safari_mock/uname" "$safari_mock/sw_vers" "$safari_mock/launchctl" "$safari_mock/stat" \
    "$safari_mock/ps" "$safari_mock/pkill" "$safari_mock/sudo" "$safari_mock/defaults" "$safari_mock/safaridriver"

PATH="$safari_mock" HOST_PYTHON="$safari_mock/python3" SAFARIDRIVER="$safari_mock/safaridriver" \
    OPENFOOD_TEST_SAFARI_SUDO_LOG="$work/safari-sudo.log" \
    bash scripts/test/m12-safari-preflight.sh "$safari_diag" > "$work/safari-preflight-pass.log" 2>&1 \
    || { cat "$work/safari-preflight-pass.log" >&2; exit 1; }
grep -Fq 'launchctl_manager=Aqua' "$safari_diag/safari-preflight.log"
grep -Fq 'Safari 26.5' "$safari_diag/safari-preflight.log"
grep -Fq 'PASS Safari WebDriver preflight' "$safari_diag/safari-preflight.log"
grep -Fq -- "-n $safari_mock/safaridriver --enable" "$work/safari-sudo.log"

# Verify m12-safari.sh fails fast in preflight before touching dart/node/cargo packaging.
safari_fail_stage="$work/safari-fail-stage"
safari_fail_diag="$work/safari-fail-diag"
mkdir -p "$safari_fail_stage" "$safari_fail_diag"
if PATH="$safari_mock" HOST_PYTHON="$safari_mock/python3" SAFARIDRIVER="$safari_mock/safaridriver" \
    OPENFOOD_SAFARI_DIAGNOSTICS_DIR="$safari_fail_diag" \
    MOCK_SAFARI_PREFLIGHT_FAIL=1 \
    bash scripts/test/m12-safari.sh "$safari_fail_stage" > "$work/safari-fail.log" 2>&1; then
    printf '%s\n' 'm12-safari.sh succeeded despite failing Safari preflight.' >&2; exit 1
fi
test ! -e "$safari_fail_stage/javascript"
test ! -e "$safari_fail_stage/dart"
grep -Fq 'GUI session unavailable' "$safari_fail_diag/safaridriver-output.log"
grep -Fq 'Safari WebDriver failure' "$safari_fail_diag/safari-webdriver-failure.txt"

# 15. Verify desktop-continuation rejects Rosetta & non-x86_64, and diagnostics collect new batch dirs.
if PATH="$rosetta_bin" GITHUB_ACTIONS=true RUNNER_ARCH=X64 GITHUB_SHA="$(git rev-parse HEAD)" \
    bash scripts/test/m12-apple-runner.sh desktop-continuation > "$work/rosetta-cont.log" 2>&1; then
    printf '%s\n' 'm12-apple-runner.sh desktop-continuation accepted Rosetta translation.' >&2
    exit 1
fi
grep -Fq 'Translated Rosetta execution cannot satisfy native macOS validation.' "$work/rosetta-cont.log"

mkdir -p "$work/diag-cont/desktop-continuation/logs" "$work/diag-cont/simulator" "$work/diag-cont/linux-arm64-dotnet/logs" "$work/diag-cont/linux-arm64-swift/logs"
printf 'phase\tevent\n' > "$work/diag-cont/desktop-continuation/phase-timings.tsv"
printf 'compat ok\n' > "$work/diag-cont/desktop-continuation/logs/compatibility.txt"
printf 'sim ok\n' > "$work/diag-cont/simulator/flutter-ios-simulator-result.txt"
printf 'dotnet arm64 ok\n' > "$work/diag-cont/linux-arm64-dotnet/logs/dotnet.txt"
printf 'swift arm64 ok\n' > "$work/diag-cont/linux-arm64-swift/logs/swift.txt"
CM_COMMIT=cm-rev-123 CM_BUILD_ID=cm-build-456 SUITE=simulator \
    python3 scripts/test/m12-diagnostics.py "$work/diag-cont" "$work/diag-cont-out"
for expected in phase-timings.tsv compatibility.txt flutter-ios-simulator-result.txt dotnet.txt swift.txt M12-DIAGNOSTICS.json M12-DIAGNOSTIC-SHA256SUMS; do
    test -f "$work/diag-cont-out/$expected"
done
grep -Fq '"validation_revision": "cm-rev-123"' "$work/diag-cont-out/M12-DIAGNOSTICS.json"
grep -Fq '"run_id": "cm-build-456"' "$work/diag-cont-out/M12-DIAGNOSTICS.json"

# 16. Verify workflow budget ceilings & batch invariants for linux-arm64-swift and intel-macos-continuation.
python3 - "$root/.github/workflows/binding-poc-native.yml" <<'PY'
from pathlib import Path
import sys
import yaml

wf = yaml.safe_load(Path(sys.argv[1]).read_text(encoding="utf-8"))
triggers = wf.get("on", wf.get(True))
assert list(triggers.keys()) == ["workflow_dispatch"], f"Unexpected triggers: {triggers}"
assert wf["permissions"] == {"contents": "read"}
jobs = wf["jobs"]
arm_swift = jobs["linux-arm64-swift"]
assert arm_swift["runs-on"] == "ubuntu-24.04-arm"
assert arm_swift["timeout-minutes"] <= 25  # (25 + 1) * $0.005 = $0.130 ceiling
assert "inputs.suite == 'flutter-ios'" in arm_swift["if"]
intel_cont = jobs["intel-macos-continuation"]
assert intel_cont["runs-on"] == "macos-15-intel"
assert intel_cont["timeout-minutes"] <= 60  # post-reset (60 + 1) * $0.062 = $3.782 ceiling
assert "inputs.suite == 'rust-ios'" in intel_cont["if"]

for job_name, max_val_min in (("intel-macos", 80), ("intel-macos-continuation", 48)):
    j = jobs[job_name]
    steps = j["steps"]
    val_steps = [s for s in steps if "--stage-only" in s.get("run", "")]
    seal_steps = [s for s in steps if s.get("id") == "seal"]
    upload_steps = [s for s in steps if s.get("name") == "Retain verified M12 evidence briefly"]
    diag_steps = [s for s in steps if s.get("name") == "Stage bounded failure diagnostics"]
    assert len(val_steps) == 1 and val_steps[0]["timeout-minutes"] <= max_val_min, f"{job_name}: bad validation step"
    assert len(seal_steps) == 1 and ".m12-validation-complete" in seal_steps[0].get("if", ""), f"{job_name}: missing seal guard"
    assert len(upload_steps) == 1 and "steps.seal.outcome == 'success'" in upload_steps[0].get("if", ""), f"{job_name}: missing upload seal guard"
    assert len(diag_steps) == 1 and "steps.seal.outcome != 'success'" in diag_steps[0].get("if", ""), f"{job_name}: missing diag guard"
PY

# 17. Verify m12-linux-arm64-dotnet.sh and m12-linux-arm64-swift.sh reject non-aarch64 hosts immediately.
if [[ $(uname -m) != aarch64 ]]; then
    if bash scripts/test/m12-linux-arm64-dotnet.sh "$work/arm64-dotnet-reject" > "$work/arm64-dotnet-reject.log" 2>&1; then
        printf '%s\n' 'm12-linux-arm64-dotnet.sh accepted non-aarch64 host.' >&2
        exit 1
    fi
    grep -Fq 'This batch requires native Linux aarch64' "$work/arm64-dotnet-reject.log"
    if bash scripts/test/m12-linux-arm64-swift.sh "$work/arm64-swift-reject" > "$work/arm64-swift-reject.log" 2>&1; then
        printf '%s\n' 'm12-linux-arm64-swift.sh accepted non-aarch64 host.' >&2
        exit 1
    fi
    grep -Fq 'This batch requires native Linux aarch64' "$work/arm64-swift-reject.log"
fi

# 18. Verify m12-physical-android.sh actually refuses emulator serials and ro.kernel.qemu=1,
#     and m12-physical-ios-verify.sh supports static-linked Runner symbols & rejects non-PASS verdicts.
revision=$(git rev-parse HEAD)
mkdir -p "$work/fake-android/platform-tools" "$work/fake-stage" "$work/fake-phys-bin"
for cmd in bash awk tr dirname python3 sha256sum grep; do
    ln -s -- "$(type -P -- "$cmd")" "$work/fake-phys-bin/$cmd"
done
cat > "$work/fake-phys-bin/git" <<SH
#!/bin/sh
if [ "\$1" = 'status' ]; then exit 0; fi
exec "$(type -P git)" "\$@"
SH
cat > "$work/fake-android/platform-tools/adb" <<'SH'
#!/bin/sh
if [ "$1" = '-s' ] && [ "$3" = 'shell' ] && [ "$4" = 'getprop' ] && [ "$5" = 'ro.kernel.qemu' ]; then
    printf '1\n'
    exit 0
fi
exit 0
SH
chmod +x "$work/fake-phys-bin/git" "$work/fake-android/platform-tools/adb"
if PATH="$work/fake-phys-bin" ANDROID_HOME="$work/fake-android" ANDROID_SERIAL=emulator-5554 \
    bash scripts/test/m12-physical-android.sh "$work/fake-stage" "$work/fake-phys-out" "$revision" > "$work/emu-serial.log" 2>&1; then
    printf '%s\n' 'm12-physical-android.sh accepted emulator-5554 serial.' >&2; exit 1
fi
grep -Fq 'Refusing to record emulator (emulator-5554)' "$work/emu-serial.log"
if PATH="$work/fake-phys-bin" ANDROID_HOME="$work/fake-android" ANDROID_SERIAL=FAKE12345 \
    bash scripts/test/m12-physical-android.sh "$work/fake-stage" "$work/fake-phys-out" "$revision" > "$work/emu-qemu.log" 2>&1; then
    printf '%s\n' 'm12-physical-android.sh accepted ro.kernel.qemu=1.' >&2; exit 1
fi
grep -Fq 'Refusing emulated Android device (ro.kernel.qemu=1' "$work/emu-qemu.log"

# Verify m12-physical-ios-verify.sh static-linked symbol check & non-PASS rejection on mocked Darwin.
mkdir -p "$work/fake-ios-bin" "$work/fake-runner.app"
printf 'runner-bin\n' > "$work/fake-runner.app/Runner"
for cmd in bash awk grep dirname python3; do
    ln -s -- "$(type -P -- "$cmd")" "$work/fake-ios-bin/$cmd"
done
cp -- "$work/fake-phys-bin/git" "$work/fake-ios-bin/git"
cat > "$work/fake-ios-bin/uname" <<'SH'
#!/bin/sh
printf 'Darwin\n'
SH
cat > "$work/fake-ios-bin/codesign" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$work/fake-ios-bin/xcodebuild" <<'SH'
#!/bin/sh
printf 'Xcode 26.6\nBuild version 17F113\n'
SH
cat > "$work/fake-ios-bin/shasum" <<'SH'
#!/bin/sh
printf '0000000000000000000000000000000000000000000000000000000000000000  %s\n' "$3"
SH
cat > "$work/fake-ios-bin/xcrun" <<'SH'
#!/bin/sh
case "$1" in
    lipo) printf 'arm64\n' ;;
    vtool) printf 'platform IOS\nminos 16.0\n' ;;
    nm) printf '0000000000001000 T _frbgen_openfood_wire__crate__init\n' ;;
    *) exit 2 ;;
esac
SH
chmod +x "$work/fake-ios-bin/"{uname,codesign,xcodebuild,shasum,xcrun}
if PATH="$work/fake-ios-bin" OPENFOOD_PHYSICAL_NONINTERACTIVE=1 OPENFOOD_IOS_DEVICE_MODEL='iPhone 15 Pro' \
    OPENFOOD_IOS_VERSION='26.5' OPENFOOD_IOS_PANTRY_VERDICT=FAIL \
    bash scripts/test/m12-physical-ios-verify.sh "$work/fake-runner.app" "$work/fake-ios-out" "$revision" > "$work/ios-fail.log" 2>&1; then
    printf '%s\n' 'm12-physical-ios-verify.sh accepted non-PASS verdict.' >&2; exit 1
fi
grep -Fq 'Physical iPhone Pantry check not confirmed (FAIL)' "$work/ios-fail.log"

# 19. Verify m12-apple-finalize.sh rejects incomplete stages (missing marker or failed phase)
#     and cleanly seals a complete desktop-continuation stage without leaving helper files behind.
fin_stage="$work/finalize-stage"
mkdir -p "$fin_stage/logs"
printf 'ok\n' > "$fin_stage/validation.log"
cat > "$fin_stage/.m12-finalize-meta.json" <<JSON
{
  "batch": "desktop-continuation",
  "channel": "GitHub-Actions",
  "target": "apple-desktop-continuation-x86_64",
  "candidate": "$revision",
  "revision": "$(git rev-parse HEAD)",
  "toolchains": ["Xcode 16.4", "Rust 1.96.0 x86_64-apple-darwin"]
}
JSON
printf 'phase\tevent\tutc\tduration_seconds\texit_code\n' > "$fin_stage/phase-timings.tsv"
for p in cargo notices dotnet-packaging jvm-packaging python-packaging javascript-packaging dart-packaging compatibility benchmarks package-integrity; do
    printf '%s\tfinish\t2026-12-15T00:00:00Z\t1\t0\n' "$p" >> "$fin_stage/phase-timings.tsv"
done

# Missing completion marker -> must fail.
if bash scripts/test/m12-apple-finalize.sh "$fin_stage" > "$work/fin-nomarker.log" 2>&1; then
    printf '%s\n' 'm12-apple-finalize.sh accepted stage without completion marker.' >&2; exit 1
fi
grep -Fq 'Apple validation completion marker is missing' "$work/fin-nomarker.log"

# Marker present, but missing required phase -> must fail.
fin_badphase="$work/finalize-badphase"
cp -R "$fin_stage" "$fin_badphase"
printf '2026-12-15T00:00:01Z\n' > "$fin_badphase/.m12-validation-complete"
grep -v '^compatibility	' "$fin_badphase/phase-timings.tsv" > "$fin_badphase/phase-timings.tmp"
mv "$fin_badphase/phase-timings.tmp" "$fin_badphase/phase-timings.tsv"
if bash scripts/test/m12-apple-finalize.sh "$fin_badphase" > "$work/fin-badphase.log" 2>&1; then
    printf '%s\n' 'm12-apple-finalize.sh accepted stage missing compatibility phase.' >&2; exit 1
fi
grep -Fq 'Required Apple validation phase did not finish with exit 0: compatibility' "$work/fin-badphase.log"

# Valid marker + all 10 phases exit 0 -> seals cleanly when git status is clean (verify helper removal + invocation).
fin_ok="$work/finalize-ok"
cp -R "$fin_stage" "$fin_ok"
printf '2026-12-15T00:00:01Z\n' > "$fin_ok/.m12-validation-complete"
python3 - "$root" "$fin_ok" <<'PY'
from pathlib import Path
import subprocess
import sys

root, stage = Path(sys.argv[1]), Path(sys.argv[2])
# Use a tiny fake git wrapper returning clean status + HEAD so finalize test works on dirty worktrees too.
bin_dir = stage.parent / "fin-bin"
bin_dir.mkdir(exist_ok=True)
real_git = subprocess.check_output(["which", "git"], text=True).strip()
git_stub = bin_dir / "git"
git_stub.write_text(f"#!/bin/sh\nif [ \"$1\" = 'status' ]; then exit 0; fi\nexec '{real_git}' \"$@\"\n", encoding="utf-8")
git_stub.chmod(0o755)
env = {"PATH": f"{bin_dir}:{subprocess.os.environ['PATH']}"}
proc = subprocess.run(["bash", str(root / "scripts/test/m12-apple-finalize.sh"), str(stage)], env=env, capture_output=True, text=True, check=False)
if proc.returncode != 0:
    raise SystemExit(f"m12-apple-finalize.sh failed: {proc.stdout}{proc.stderr}")
assert not (stage / ".m12-validation-complete").exists()
assert not (stage / ".m12-finalize-meta.json").exists()
assert (stage / "M12-PROVENANCE.json").is_file()
assert (stage / "M12-SHA256SUMS").is_file()
PY

# 20. Verify read-only Mach-O LC_BUILD_VERSION + LC_LOAD_DYLIB parser extracts minos/sdk/dylibs accurately.
python3 - "$work/fake-macho.dylib" <<'PY'
from pathlib import Path
import struct
import sys

out = Path(sys.argv[1])
dylib_name = b"/usr/lib/libSystem.B.dylib\x00"
dylib_cmdsize = (24 + len(dylib_name) + 7) & ~7
dylib_cmd = struct.pack("<6I", 0x0C, dylib_cmdsize, 24, 0, 0, 0) + dylib_name
dylib_cmd += b"\x00" * (dylib_cmdsize - len(dylib_cmd))
build_cmd = struct.pack("<6I", 0x32, 24, 1, (13 << 16), (15 << 16) | (5 << 8), 0)
header = struct.pack("<8I", 0xFEEDFACF, 0x01000007, 3, 6, 2, len(build_cmd) + len(dylib_cmd), 0, 0)
out.write_bytes(header + build_cmd + dylib_cmd)

data = out.read_bytes()
assert struct.unpack_from("<I", data, 0)[0] == 0xFEEDFACF
ncmds = struct.unpack_from("<I", data, 16)[0]
offset, builds, dylibs = 32, [], []
for _ in range(ncmds):
    cmd, cmdsize = struct.unpack_from("<2I", data, offset)
    if cmd == 0x32:
        platform, minos, sdk, _ = struct.unpack_from("<4I", data, offset + 8)
        ver = lambda v: f"{(v >> 16) & 0xFFFF}.{(v >> 8) & 0xFF}.{v & 0xFF}"
        builds.append(f"platform={platform} minos={ver(minos)} sdk={ver(sdk)}")
    elif cmd == 0x0C:
        str_off = struct.unpack_from("<I", data, offset + 8)[0]
        dylibs.append(data[offset + str_off : offset + cmdsize].split(b"\x00", 1)[0].decode())
    offset += cmdsize
assert builds == ["platform=1 minos=13.0.0 sdk=15.5.0"], builds
assert dylibs == ["/usr/lib/libSystem.B.dylib"], dylibs
PY

printf '%s\n' 'M12 Apple validation infrastructure checks passed.'
