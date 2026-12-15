#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
source scripts/test/m12-phases.sh
if [[ $# != 2 || $(uname -s) != Darwin ]]; then
    printf '%s\n' 'Usage on macOS: bash scripts/test/m12-apple.sh <desktop|desktop-continuation|swift-ios|simulator|safari> <existing-evidence-directory>' >&2
    exit 2
fi
batch=$1
stage=$(cd -- "$2" && pwd)
export MACOSX_DEPLOYMENT_TARGET=13.0
export COPYFILE_DISABLE=1

case "$batch" in
    desktop)
        packages="$stage/packages"
        mkdir -p "$stage/logs" "$packages"
        export M12_PHASE_TIMINGS="$stage/phase-timings.tsv"
        printf 'phase\tevent\tutc\tduration_seconds\texit_code\n' > "$M12_PHASE_TIMINGS"
        export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$root/target/m12-apple}"
        python=${PYTHON:-python3}
        host_arch=$(uname -m)

        # Archive consumers resolve only the fresh artifacts staged by this run.
        OPENFOOD_VERIFIED_ARCHIVES="$packages/cargo" \
            m12_phase cargo "$stage/logs/cargo.txt" bash scripts/test/rust-packages.sh
        check_msrv() {
            local msrv_target status=0
            msrv_target=$(mktemp -d)
            CARGO_TARGET_DIR="$msrv_target" cargo +1.91.0 check --locked --workspace --all-targets --all-features || status=$?
            rm -rf -- "$msrv_target"
            return "$status"
        }
        m12_phase rust-msrv "$stage/logs/rust-msrv.txt" check_msrv
        m12_phase notices "$stage/logs/notices.txt" "$python" scripts/package/third-party-notices.py --check

        OPENFOOD_SWIFT_CLEAN_TARGETS=1 \
            m12_phase swift-packaging "$stage/logs/swift-packaging.txt" bash scripts/package/swift.sh "$packages/swift"
        export OPENFOOD_M12_BINDGEN="$(cd -- "$CARGO_TARGET_DIR" && pwd)/debug/openfood-bindgen"
        test -x "$OPENFOOD_M12_BINDGEN"
        m12_phase swift "$stage/logs/swift.txt" bash scripts/test/swift-packages.sh "$packages/swift"
        case "${OPENFOOD_APPLE_SWIFT_IOS:-1}" in
            1) m12_phase swift-ios "$stage/logs/swift-ios.txt" bash scripts/test/m12-swift-ios.sh "$packages/swift" ;;
            0) printf '%s\n' '[M12] Skipping swift-ios in desktop batch (tracked as a separate iOS simulator runtime gate).' >&2 ;;
            *)
                printf 'Invalid OPENFOOD_APPLE_SWIFT_IOS value (expected 0 or 1): %s\n' "${OPENFOOD_APPLE_SWIFT_IOS}" >&2
                exit 2
                ;;
        esac

        m12_phase dotnet-packaging "$stage/logs/dotnet-packaging.txt" bash scripts/package/dotnet.sh "$packages/dotnet"
        m12_phase dotnet "$stage/logs/dotnet.txt" bash scripts/test/dotnet-packages.sh "$packages/dotnet"
        m12_phase jvm-packaging "$stage/logs/jvm-packaging.txt" bash scripts/package/jvm.sh "$packages/jvm"
        m12_phase jvm "$stage/logs/jvm.txt" bash scripts/test/jvm-packages.sh "$packages/jvm"
        m12_phase python-packaging "$stage/logs/python-packaging.txt" bash scripts/package/python.sh "$packages/python"
        m12_phase python "$stage/logs/python.txt" "$python" scripts/test/m12-installed.py python "$packages/python"
        m12_phase javascript-packaging "$stage/logs/javascript-packaging.txt" bash scripts/package/javascript.sh "$packages/javascript"
        m12_phase javascript "$stage/logs/javascript.txt" "$python" scripts/test/m12-installed.py javascript "$packages/javascript"
        m12_phase dart-packaging "$stage/logs/dart-packaging.txt" bash scripts/package/dart.sh --web "$packages/dart"
        m12_phase dart "$stage/logs/dart.txt" bash scripts/test/dart-packages.sh --archives "$packages/dart"

        df -h "$root" "${RUNNER_TEMP:-/tmp}" >&2 || true
        m12_phase compatibility "$stage/logs/compatibility.txt" bash scripts/test/compatibility.sh
        rm -rf -- "$root/target/compatibility"
        df -h "$root" "${RUNNER_TEMP:-/tmp}" >&2 || true

        m12_phase benchmarks "$stage/logs/benchmark.txt" bash scripts/test/release-benchmarks.sh
        cp -- "$stage/logs/benchmark.txt" "$stage/platform-benchmark.txt"
        rm -rf -- "$CARGO_TARGET_DIR/bench-tls"
        df -h "$root" "${RUNNER_TEMP:-/tmp}" >&2 || true

        verify_apple_packages() {
            "$python" scripts/package/verify-release-candidate.py 0.1.0 "$packages" --apple-desktop
            (cd -- "$packages" && shasum -a 256 -c SHA256SUMS.txt)
            local inspect_dir status=0
            inspect_dir=$(mktemp -d)
            "$python" - "$packages" "$inspect_dir" "$host_arch" <<'PY' || status=$?
from pathlib import Path
import plistlib
import struct
import subprocess
import sys
import tarfile
from zipfile import ZipFile

packages = Path(sys.argv[1])
inspect = Path(sys.argv[2])
host_arch = sys.argv[3]
native_counts = {}

def report_macho_deployment(path: Path, label: str) -> None:
    data = path.read_bytes()
    if len(data) < 32 or struct.unpack_from("<I", data, 0)[0] != 0xFEEDFACF:
        return
    ncmds = struct.unpack_from("<I", data, 16)[0]
    offset = 32
    builds, dylibs = [], []
    for _ in range(ncmds):
        if offset + 8 > len(data):
            break
        cmd, cmdsize = struct.unpack_from("<2I", data, offset)
        if cmdsize < 8 or offset + cmdsize > len(data):
            break
        if cmd == 0x32 and cmdsize >= 24:  # LC_BUILD_VERSION
            platform, minos, sdk, _ = struct.unpack_from("<4I", data, offset + 8)
            ver = lambda v: f"{(v >> 16) & 0xFFFF}.{(v >> 8) & 0xFF}.{v & 0xFF}"
            builds.append(f"platform={platform} minos={ver(minos)} sdk={ver(sdk)}")
        elif cmd in (0x0C, 0x80000018, 0x8000001F, 0x80000022) and cmdsize >= 12:
            str_off = struct.unpack_from("<I", data, offset + 8)[0]
            if str_off < cmdsize:
                name = data[offset + str_off : offset + cmdsize].split(b"\x00", 1)[0].decode("utf-8", "replace")
                if name:
                    dylibs.append(name)
        offset += cmdsize
    print(f"Mach-O metadata {label}: build=[{', '.join(builds)}] dylibs=[{', '.join(dylibs)}]")

def check_lipo(path: Path, expected_archs: set[str], label: str) -> None:
    out = subprocess.check_output(["xcrun", "lipo", "-archs", str(path)], text=True).strip()
    actual = set(out.split())
    if actual != expected_archs:
        raise SystemExit(f"{label}: expected Mach-O archs {sorted(expected_archs)}, found {sorted(actual)}")

def extract_and_check(ecosystem: str, archive: Path, suffix: str) -> None:
    count = 0
    if archive.suffix in (".gz", ".tgz"):
        with tarfile.open(archive) as tf:
            for m in tf.getmembers():
                if m.isfile() and m.name.endswith(suffix):
                    out = inspect / f"{ecosystem}-{archive.stem}-{count}-{Path(m.name).name}"
                    out.write_bytes(tf.extractfile(m).read())
                    check_lipo(out, {host_arch}, f"{archive.name}:{m.name}")
                    count += 1
    else:
        with ZipFile(archive) as zf:
            for name in zf.namelist():
                if name.endswith(suffix):
                    out = inspect / f"{ecosystem}-{archive.stem}-{count}-{Path(name).name}"
                    out.write_bytes(zf.read(name))
                    check_lipo(out, {host_arch}, f"{archive.name}:{name}")
                    if ecosystem == "python":
                        report_macho_deployment(out, f"{archive.name}:{name}")
                    count += 1
    native_counts[ecosystem] = native_counts.get(ecosystem, 0) + count

for tar_path in sorted((packages / "dart").glob("*.tar.gz")):
    extract_and_check("dart", tar_path, ".dylib")
for whl in sorted((packages / "python").glob("*.whl")):
    extract_and_check("python", whl, ".so")
    extract_and_check("python", whl, ".dylib")
for tgz in sorted((packages / "javascript").glob("*.tgz")):
    extract_and_check("javascript", tgz, ".node")
    extract_and_check("javascript", tgz, ".dylib")
for jar in sorted((packages / "jvm").glob("*-0.1.0.jar")):
    extract_and_check("jvm", jar, ".dylib")
for nupkg in sorted((packages / "dotnet").glob("*.nupkg")):
    extract_and_check("dotnet", nupkg, ".dylib")

expected_counts = {"dart": 3, "python": 3, "javascript": 3, "jvm": 3, "dotnet": 3}
if native_counts != expected_counts:
    raise SystemExit(f"Unexpected native Mach-O counts: {native_counts}")

slice_count = 0
for name, module in (
    ("openfood", "OpenFoodBridgeFFI"),
    ("openfood-off", "OpenFoodOffNative"),
    ("openfood-usda", "OpenFoodUsdaNative"),
):
    archive = packages / "swift" / f"{name}-swift-0.1.0.tar.gz"
    with tarfile.open(archive) as tf:
        plist_name = f"{name}/Native/{module}.xcframework/Info.plist"
        plist = plistlib.loads(tf.extractfile(tf.getmember(plist_name)).read())
        for idx, entry in enumerate(plist["AvailableLibraries"]):
            lib_id = entry["LibraryIdentifier"]
            lib_path = entry["LibraryPath"]
            expected_archs = set(entry["SupportedArchitectures"])
            if lib_path.endswith(".framework"):
                stem = Path(lib_path).stem
                if entry["SupportedPlatform"] == "macos":
                    member_name = f"{name}/Native/{module}.xcframework/{lib_id}/{lib_path}/Versions/A/{stem}"
                else:
                    member_name = f"{name}/Native/{module}.xcframework/{lib_id}/{lib_path}/{stem}"
            else:
                member_name = f"{name}/Native/{module}.xcframework/{lib_id}/{lib_path}"
            member = tf.getmember(member_name)
            out = inspect / f"swift-{name}-{idx}-{Path(member_name).name}"
            out.write_bytes(tf.extractfile(member).read())
            check_lipo(out, expected_archs, f"{archive.name}:{member_name}")
            slice_count += 1

if slice_count != 9:
    raise SystemExit(f"Expected 9 Apple XCFramework slices, verified {slice_count}")
print(f"Verified 15 native {host_arch} Mach-O libraries and {slice_count} Apple XCFramework slices.")
PY
            rm -rf -- "$inspect_dir"
            return "$status"
        }
        m12_phase package-integrity "$stage/logs/package-integrity.txt" verify_apple_packages
        ;;
    desktop-continuation)
        # Bounded Intel macOS continuation batch: preserves all 7-SDK release-profile
        # compatibility tests, 7-SDK release benchmarks, 30 host archive integrity &
        # 15 native Mach-O checks, and sealed provenance without repeating the 5-target
        # XCFramework rebuild or installed consumers already passed in attempt 3.
        packages="$stage/packages"
        mkdir -p "$stage/logs" "$packages"
        export M12_PHASE_TIMINGS="$stage/phase-timings.tsv"
        printf 'phase\tevent\tutc\tduration_seconds\texit_code\n' > "$M12_PHASE_TIMINGS"
        export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$root/target/m12-apple}"
        python=${PYTHON:-python3}
        host_arch=$(uname -m)

        OPENFOOD_VERIFIED_ARCHIVES="$packages/cargo" \
            m12_phase cargo "$stage/logs/cargo.txt" bash scripts/test/rust-packages.sh
        m12_phase notices "$stage/logs/notices.txt" "$python" scripts/package/third-party-notices.py --check
        m12_phase dotnet-packaging "$stage/logs/dotnet-packaging.txt" bash scripts/package/dotnet.sh "$packages/dotnet"
        m12_phase jvm-packaging "$stage/logs/jvm-packaging.txt" bash scripts/package/jvm.sh "$packages/jvm"
        m12_phase python-packaging "$stage/logs/python-packaging.txt" bash scripts/package/python.sh "$packages/python"
        m12_phase javascript-packaging "$stage/logs/javascript-packaging.txt" bash scripts/package/javascript.sh "$packages/javascript"
        m12_phase dart-packaging "$stage/logs/dart-packaging.txt" bash scripts/package/dart.sh --web "$packages/dart"

        # jvm-packaging already builds openfood-bindgen into $CARGO_TARGET_DIR/debug/openfood-bindgen
        # with remap-rustflags.sh; avoid a redundant ~3m un-remapped rebuild if it is already present.
        export OPENFOOD_M12_BINDGEN="$(cd -- "$CARGO_TARGET_DIR" && pwd)/debug/openfood-bindgen"
        if [[ ! -x $OPENFOOD_M12_BINDGEN ]]; then
            cargo build --locked -p openfood-uniffi --features bindgen --bin openfood-bindgen
        fi
        test -x "$OPENFOOD_M12_BINDGEN"

        df -h "$root" "${RUNNER_TEMP:-/tmp}" >&2 || true
        m12_phase compatibility "$stage/logs/compatibility.txt" bash scripts/test/compatibility.sh
        rm -rf -- "$root/target/compatibility"
        df -h "$root" "${RUNNER_TEMP:-/tmp}" >&2 || true

        m12_phase benchmarks "$stage/logs/benchmark.txt" bash scripts/test/release-benchmarks.sh
        cp -- "$stage/logs/benchmark.txt" "$stage/platform-benchmark.txt"
        rm -rf -- "$CARGO_TARGET_DIR/bench-tls"
        df -h "$root" "${RUNNER_TEMP:-/tmp}" >&2 || true

        verify_continuation_packages() {
            "$python" scripts/package/verify-release-candidate.py 0.1.0 "$packages" --native-desktop
            (cd -- "$packages" && shasum -a 256 -c SHA256SUMS.txt)
            local inspect_dir status=0
            inspect_dir=$(mktemp -d)
            "$python" - "$packages" "$inspect_dir" "$host_arch" <<'PY' || status=$?
from pathlib import Path
import struct
import subprocess
import sys
import tarfile
from zipfile import ZipFile

packages = Path(sys.argv[1])
inspect = Path(sys.argv[2])
host_arch = sys.argv[3]
native_counts = {}

def report_macho_deployment(path: Path, label: str) -> None:
    data = path.read_bytes()
    if len(data) < 32 or struct.unpack_from("<I", data, 0)[0] != 0xFEEDFACF:
        return
    ncmds = struct.unpack_from("<I", data, 16)[0]
    offset = 32
    builds, dylibs = [], []
    for _ in range(ncmds):
        if offset + 8 > len(data):
            break
        cmd, cmdsize = struct.unpack_from("<2I", data, offset)
        if cmdsize < 8 or offset + cmdsize > len(data):
            break
        if cmd == 0x32 and cmdsize >= 24:  # LC_BUILD_VERSION
            platform, minos, sdk, _ = struct.unpack_from("<4I", data, offset + 8)
            ver = lambda v: f"{(v >> 16) & 0xFFFF}.{(v >> 8) & 0xFF}.{v & 0xFF}"
            builds.append(f"platform={platform} minos={ver(minos)} sdk={ver(sdk)}")
        elif cmd in (0x0C, 0x80000018, 0x8000001F, 0x80000022) and cmdsize >= 12:
            str_off = struct.unpack_from("<I", data, offset + 8)[0]
            if str_off < cmdsize:
                name = data[offset + str_off : offset + cmdsize].split(b"\x00", 1)[0].decode("utf-8", "replace")
                if name:
                    dylibs.append(name)
        offset += cmdsize
    print(f"Mach-O metadata {label}: build=[{', '.join(builds)}] dylibs=[{', '.join(dylibs)}]")

def check_lipo(path: Path, expected_archs: set[str], label: str) -> None:
    out = subprocess.check_output(["xcrun", "lipo", "-archs", str(path)], text=True).strip()
    actual = set(out.split())
    if actual != expected_archs:
        raise SystemExit(f"{label}: expected Mach-O archs {sorted(expected_archs)}, found {sorted(actual)}")

def extract_and_check(ecosystem: str, archive: Path, suffix: str) -> None:
    count = 0
    if archive.suffix in (".gz", ".tgz"):
        with tarfile.open(archive) as tf:
            for m in tf.getmembers():
                if m.isfile() and m.name.endswith(suffix):
                    out = inspect / f"{ecosystem}-{archive.stem}-{count}-{Path(m.name).name}"
                    out.write_bytes(tf.extractfile(m).read())
                    check_lipo(out, {host_arch}, f"{archive.name}:{m.name}")
                    count += 1
    else:
        with ZipFile(archive) as zf:
            for name in zf.namelist():
                if name.endswith(suffix):
                    out = inspect / f"{ecosystem}-{archive.stem}-{count}-{Path(name).name}"
                    out.write_bytes(zf.read(name))
                    check_lipo(out, {host_arch}, f"{archive.name}:{name}")
                    if ecosystem == "python":
                        report_macho_deployment(out, f"{archive.name}:{name}")
                    count += 1
    native_counts[ecosystem] = native_counts.get(ecosystem, 0) + count

for tar_path in sorted((packages / "dart").glob("*.tar.gz")):
    extract_and_check("dart", tar_path, ".dylib")
for whl in sorted((packages / "python").glob("*.whl")):
    extract_and_check("python", whl, ".so")
    extract_and_check("python", whl, ".dylib")
for tgz in sorted((packages / "javascript").glob("*.tgz")):
    extract_and_check("javascript", tgz, ".node")
    extract_and_check("javascript", tgz, ".dylib")
for jar in sorted((packages / "jvm").glob("*-0.1.0.jar")):
    extract_and_check("jvm", jar, ".dylib")
for nupkg in sorted((packages / "dotnet").glob("*.nupkg")):
    extract_and_check("dotnet", nupkg, ".dylib")

expected_counts = {"dart": 3, "python": 3, "javascript": 3, "jvm": 3, "dotnet": 3}
if native_counts != expected_counts:
    raise SystemExit(f"Unexpected native Mach-O counts: {native_counts}")
print(f"Verified 15 native {host_arch} Mach-O libraries across 30 host archives.")
PY
            rm -rf -- "$inspect_dir"
            return "$status"
        }
        m12_phase package-integrity "$stage/logs/package-integrity.txt" verify_continuation_packages
        ;;
    swift-ios)
        mkdir -p "$stage/logs" "$stage/packages"
        export M12_PHASE_TIMINGS="$stage/phase-timings.tsv"
        printf 'phase\tevent\tutc\tduration_seconds\texit_code\n' > "$M12_PHASE_TIMINGS"
        export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$root/target/m12-apple}"
        if [[ -n ${OPENFOOD_SWIFT_ARCHIVES:-} ]]; then
            swift_archives=$(cd -- "$OPENFOOD_SWIFT_ARCHIVES" && pwd)
        else
            swift_archives="$stage/packages/swift"
            OPENFOOD_SWIFT_CLEAN_TARGETS=1 \
                m12_phase swift-packaging "$stage/logs/swift-packaging.txt" bash scripts/package/swift.sh "$swift_archives"
        fi
        m12_phase swift-ios "$stage/logs/swift-ios.txt" bash scripts/test/m12-swift-ios.sh "$swift_archives"
        ;;
    simulator)
        bash scripts/test/m12-flutter-ios.sh simulator "$stage"
        ;;
    safari)
        bash scripts/test/m12-safari.sh "$stage"
        ;;
    *) printf 'Unknown Apple validation batch: %s\n' "$batch" >&2; exit 2 ;;
esac
