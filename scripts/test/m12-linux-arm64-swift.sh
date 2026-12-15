#!/usr/bin/env bash
set -euo pipefail

# Targeted M12 Linux ARM64 validation batch for Swift 6.0.3 (simultaneously
# validating native Linux ARM64 SwiftPM packaging/consumers/compatibility and
# the declared swift-tools-version: 6.0 minimum floor).

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
source scripts/package/new-output-directory.sh
source scripts/test/m12-tools.sh
source scripts/test/m12-phases.sh

if [[ $# -lt 1 || $# -gt 2 ]]; then
    printf 'Usage: %s <new-evidence-directory> [candidate-sha]\n' "$0" >&2
    exit 2
fi

stage_arg=$1
candidate=${2:-b75a98ca416cdd6f2a08734ccca20b966de5b7c2}

if [[ $(uname -s) != Linux || $(uname -m) != aarch64 ]]; then
    printf 'This batch requires native Linux aarch64 (found %s/%s).\n' "$(uname -s)" "$(uname -m)" >&2
    exit 2
fi
if [[ ${GITHUB_ACTIONS:-} == true ]]; then
    test "${RUNNER_OS:-}:${RUNNER_ARCH:-}" = 'Linux:ARM64'
fi

m12_require_commands git cargo rustc python3 sha256sum readelf openssl pkg-config tar curl gpg

revision=${OPENFOOD_VALIDATION_REVISION:-${GITHUB_SHA:-$(git rev-parse HEAD)}}
test "$(git rev-parse HEAD)" = "$revision"
test -z "$(git status --porcelain)"
if [[ $(git rev-parse --is-shallow-repository) == true ]]; then
    git fetch --no-tags --unshallow origin
fi
git merge-base --is-ancestor "$candidate" "$revision"
if ! git diff --quiet "$candidate" HEAD -- Cargo.toml Cargo.lock rust-toolchain.toml \
    LICENSE-MIT LICENSE-APACHE THIRD_PARTY_NOTICES.txt crates bindings \
    packages ':(exclude,glob)packages/**/tests/**'; then
    printf '%s\n' 'The SDK sources, dependency lock or licenses differ from the accepted candidate.' >&2
    exit 1
fi

[[ $(rustc --print host-tuple) == 'aarch64-unknown-linux-gnu' ]]

tools=$(mktemp -d)
trap 'rm -rf -- "$tools"' EXIT

if [[ -z ${SWIFT:-} ]]; then
    swift_version_tag=6.0.3
    swift_release="swift-${swift_version_tag}-RELEASE-ubuntu24.04-aarch64"
    swift_url="https://download.swift.org/swift-${swift_version_tag}-release/ubuntu2404-aarch64/swift-${swift_version_tag}-RELEASE/${swift_release}.tar.gz"
    swift_release_fingerprint='52BB7E3DE28A71BE22EC05FFEF80A866B47A981F'

    gnupg_home="$tools/gnupg"
    mkdir -m 700 -p "$gnupg_home"
    curl --proto '=https' --tlsv1.2 -fsSL 'https://swift.org/keys/release-key-swift-6.x.asc' \
        -o "$tools/release-key-swift-6.x.asc"
    GNUPGHOME="$gnupg_home" gpg --batch --import "$tools/release-key-swift-6.x.asc" >/dev/null 2>&1
    actual_fpr=$(GNUPGHOME="$gnupg_home" gpg --batch --with-colons --fingerprint | awk -F: '$1 == "fpr" { print $10; exit }')
    if [[ $actual_fpr != "$swift_release_fingerprint" ]]; then
        printf 'Unexpected Swift release key fingerprint: %s\n' "$actual_fpr" >&2
        exit 1
    fi

    curl --proto '=https' --tlsv1.2 -fsSL "$swift_url" -o "$tools/${swift_release}.tar.gz"
    curl --proto '=https' --tlsv1.2 -fsSL "${swift_url}.sig" -o "$tools/${swift_release}.tar.gz.sig"
    verify_status=$(GNUPGHOME="$gnupg_home" gpg --batch --status-fd=1 --verify \
        "$tools/${swift_release}.tar.gz.sig" "$tools/${swift_release}.tar.gz" 2>/dev/null)
    GNUPGHOME="$gnupg_home" gpgconf --kill all >/dev/null 2>&1 || true
    if ! grep -Eq "^\[GNUPG:\] VALIDSIG [0-9A-F]+ .* ${swift_release_fingerprint}$|^\[GNUPG:\] VALIDSIG ${swift_release_fingerprint} " <<< "$verify_status"; then
        printf 'Swift tarball GPG signature verification failed.\n' >&2
        exit 1
    fi

    tar -xzf "$tools/${swift_release}.tar.gz" -C "$tools"
    rm -f -- "$tools/${swift_release}.tar.gz" "$tools/${swift_release}.tar.gz.sig"
    export SWIFT_BIN="$tools/${swift_release}/usr/bin"
    export SWIFT="$SWIFT_BIN/swift"
    export SWIFTC="$SWIFT_BIN/swiftc"
    export PATH="$SWIFT_BIN:$PATH"
else
    SWIFT_BIN=$(cd -- "$(dirname -- "$(command -v -- "$SWIFT")")" && pwd)
    export SWIFT_BIN
    export SWIFTC="${SWIFTC:-$SWIFT_BIN/swiftc}"
fi

swift_ver_out=$("$SWIFT" --version)
printf '%s\n' "$swift_ver_out"
grep -Fq 'Target: aarch64-unknown-linux-gnu' <<< "$swift_ver_out"
swift_ver_num=$(sed -n '1s/.*Swift version \([0-9.][0-9.]*\).*/\1/p' <<< "$swift_ver_out")
if [[ -z $swift_ver_num ]]; then
    printf 'Unable to parse Swift version from: %s\n' "$swift_ver_out" >&2
    exit 1
fi

openfood_new_output_directory "$stage_arg"
stage=$(cd -- "$stage_arg" && pwd)
packages="$stage/packages"
mkdir -p "$stage/logs" "$packages"
export M12_PHASE_TIMINGS="$stage/phase-timings.tsv"
printf 'phase\tevent\tutc\tduration_seconds\texit_code\n' > "$M12_PHASE_TIMINGS"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$root/target/m12-linux-arm64-swift}"

{
    printf 'Rust %s aarch64-unknown-linux-gnu\n' "$(rustc --version | cut -d' ' -f2)"
    printf 'Swift %s aarch64-unknown-linux-gnu\n' "$swift_ver_num"
    printf 'glibc %s\n' "$(getconf GNU_LIBC_VERSION 2>/dev/null || printf 'unknown')"
} > "$stage/logs/toolchains.txt"

m12_phase swift-packaging "$stage/logs/swift-packaging.txt" bash scripts/package/swift.sh "$packages/swift"
export OPENFOOD_M12_BINDGEN="$(cd -- "$CARGO_TARGET_DIR" && pwd)/debug/openfood-bindgen"
test -x "$OPENFOOD_M12_BINDGEN"
m12_phase swift "$stage/logs/swift.txt" bash scripts/test/swift-packages.sh "$packages/swift"
m12_phase compatibility "$stage/logs/compatibility.txt" bash scripts/test/compatibility.sh swift
rm -rf -- "$root/target/compatibility"

verify_swift_arm64_packages() {
    python3 - "$packages" "$root/THIRD_PARTY_NOTICES.txt" <<'PY'
from hashlib import sha256
from pathlib import Path
import re
import struct
import subprocess
import sys
import tarfile
import tempfile

packages = Path(sys.argv[1])
expected_notice = Path(sys.argv[2]).read_bytes()
version = "0.1.0"
expected_specs = [
    ("openfood", "openfood-swift-core", "libopenfood_uniffi.so"),
    ("openfood-off", "openfood-swift-off", "libopenfood_off_native.so"),
    ("openfood-usda", "openfood-swift-usda", "libopenfood_usda_native.so"),
]
files = []
with tempfile.TemporaryDirectory() as work:
    work_dir = Path(work)
    for name, pc_name, lib_name in expected_specs:
        archive = packages / "swift" / f"{name}-swift-{version}.tar.gz"
        if not archive.is_file():
            raise SystemExit(f"Missing package: {archive}")
        files.append(archive)
        with tarfile.open(archive) as tf:
            manifest = tf.extractfile(tf.getmember(f"{name}/Package.swift")).read().decode("utf-8")
            if f'name: "{name}"' not in manifest:
                raise SystemExit(f"{archive.name}: Package.swift missing package name {name}")
            if "swift-tools-version: 6.0" not in manifest:
                raise SystemExit(f"{archive.name}: unexpected swift-tools-version")
            pc = tf.extractfile(tf.getmember(f"{name}/Native/lib/pkgconfig/{pc_name}.pc")).read().decode("utf-8")
            if f"Name: {pc_name}" not in pc or f"Version: {version}" not in pc:
                raise SystemExit(f"{archive.name}: invalid pkg-config metadata")
            for required in ("LICENSE-MIT", "LICENSE-APACHE"):
                if not tf.getmember(f"{name}/{required}").size:
                    raise SystemExit(f"{archive.name}: empty {required}")
            if tf.extractfile(tf.getmember(f"{name}/THIRD_PARTY_NOTICES.txt")).read() != expected_notice:
                raise SystemExit(f"{archive.name}: missing or stale THIRD_PARTY_NOTICES.txt")
            native_member = f"{name}/Native/lib/{lib_name}"
            payload = tf.extractfile(tf.getmember(native_member)).read()
            if payload[:4] != b"\x7fELF" or payload[4] != 2 or payload[5] != 1:
                raise SystemExit(f"{archive.name}:{native_member}: not 64-bit little-endian ELF")
            e_machine = struct.unpack_from("<H", payload, 18)[0]
            if e_machine != 183:  # EM_AARCH64
                raise SystemExit(f"{archive.name}:{native_member}: expected EM_AARCH64 (183), got {e_machine}")
            so_path = work_dir / lib_name
            so_path.write_bytes(payload)
            ver_out = subprocess.check_output(["readelf", "-V", str(so_path)], text=True)
            glibc_vers = [
                tuple(int(part) for part in m.group(1).split("."))
                for m in re.finditer(r"Name:\s+GLIBC_([0-9]+(?:\.[0-9]+)+)", ver_out)
            ]
            max_glibc = max(glibc_vers) if glibc_vers else ()
            if max_glibc and max_glibc > (2, 34):
                raise SystemExit(f"{archive.name}:{native_member}: exceeds GLIBC_2.34 ({max_glibc})")
            print(f"Verified {archive.name} -> {native_member} (EM_AARCH64, max GLIBC {'.'.join(map(str, max_glibc)) or 'none'})")

    unexpected = set(p for p in packages.rglob("*") if p.is_file()) - set(files)
    unexpected.discard(packages / "SHA256SUMS.txt")
    if unexpected:
        raise SystemExit(f"Unexpected files under {packages}: {sorted(str(p) for p in unexpected)}")

    sums_path = packages / "SHA256SUMS.txt"
    with sums_path.open("w", encoding="utf-8", newline="\n") as out:
        for artifact in sorted(files):
            digest = sha256(artifact.read_bytes()).hexdigest()
            out.write(f"{digest}  {artifact.relative_to(packages).as_posix()}\n")

print(f"Verified {len(files)} Linux ARM64 Swift archives and AArch64 ELF payloads.")
PY
    (cd -- "$packages" && sha256sum --strict --check SHA256SUMS.txt)
}
m12_phase package-integrity "$stage/logs/package-integrity.txt" verify_swift_arm64_packages

provenance_toolchains=()
while IFS= read -r label; do
    provenance_toolchains+=(--toolchain "$label")
done < "$stage/logs/toolchains.txt"

channel=${OPENFOOD_VALIDATION_CHANNEL:-"GitHub Actions standard"}
python3 scripts/test/m12-evidence.py record --stage "$stage" --candidate "$candidate" --revision "$revision" \
    --channel "$channel" --target "linux-arm64-swift-${swift_ver_num}" "${provenance_toolchains[@]}"
python3 scripts/test/m12-evidence.py verify --stage "$stage" --candidate "$candidate" --revision "$revision" \
    --channel "$channel" --target "linux-arm64-swift-${swift_ver_num}"
printf 'PASS targeted Linux ARM64 Swift %s validation.\n' "$swift_ver_num"
