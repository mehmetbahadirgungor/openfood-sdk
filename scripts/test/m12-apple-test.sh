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

printf '%s\n' 'M12 Apple validation infrastructure checks passed.'
