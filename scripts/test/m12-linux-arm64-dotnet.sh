#!/usr/bin/env bash
set -euo pipefail

# Targeted M12 Linux ARM64 validation batch for exact .NET SDK 10.0.405 parity.
# Verifies native Linux ARM64 packaging, isolated Rust-free .NET consumers,
# cross-SDK compatibility (dotnet target), ELF AArch64 / <= GLIBC_2.34 binary
# integrity, SHA-256 package sums, and sealed M12 provenance.

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
source scripts/package/new-output-directory.sh
source scripts/test/m12-tools.sh
source scripts/test/m12-dotnet.sh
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

m12_require_commands git cargo rustc python3 sha256sum readelf openssl "${DOTNET:-dotnet}"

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
dotnet_bin=${DOTNET:-dotnet}
m12_verify_dotnet "$dotnet_bin"
dotnet_info=$("$dotnet_bin" --info)
grep -Eq 'Architecture:[[:space:]]+arm64[[:space:]]*$' <<< "$dotnet_info"

openfood_new_output_directory "$stage_arg"
stage=$(cd -- "$stage_arg" && pwd)
packages="$stage/packages"
mkdir -p "$stage/logs" "$packages"
export M12_PHASE_TIMINGS="$stage/phase-timings.tsv"
printf 'phase\tevent\tutc\tduration_seconds\texit_code\n' > "$M12_PHASE_TIMINGS"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$root/target/m12-linux-arm64-dotnet}"

{
    printf 'Rust %s aarch64-unknown-linux-gnu\n' "$(rustc --version | cut -d' ' -f2)"
    printf 'dotnet %s linux-arm64\n' "$("$dotnet_bin" --version | tr -d '\r')"
    printf 'glibc %s\n' "$(getconf GNU_LIBC_VERSION 2>/dev/null || printf 'unknown')"
} > "$stage/logs/toolchains.txt"

m12_phase dotnet-packaging "$stage/logs/dotnet-packaging.txt" bash scripts/package/dotnet.sh "$packages/dotnet"
m12_phase dotnet "$stage/logs/dotnet.txt" bash scripts/test/dotnet-packages.sh "$packages/dotnet"
m12_phase compatibility "$stage/logs/compatibility.txt" bash scripts/test/compatibility.sh dotnet
rm -rf -- "$root/target/compatibility"

verify_dotnet_arm64_packages() {
    python3 - "$packages" "$root/THIRD_PARTY_NOTICES.txt" <<'PY'
from hashlib import sha256
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile
from xml.etree import ElementTree
from zipfile import ZipFile

packages = Path(sys.argv[1])
expected_notice = Path(sys.argv[2]).read_bytes()
version = "0.1.0"
expected_specs = [
    ("OpenFood", "libopenfood_csharp.so"),
    ("OpenFood.Off", "libopenfood_off_native.so"),
    ("OpenFood.Usda", "libopenfood_usda_native.so"),
]
files = []
with tempfile.TemporaryDirectory() as work:
    work_dir = Path(work)
    for nuget_id, lib_name in expected_specs:
        nupkg = packages / "dotnet" / f"{nuget_id}.{version}.nupkg"
        if not nupkg.is_file():
            raise SystemExit(f"Missing package: {nupkg}")
        files.append(nupkg)
        with ZipFile(nupkg) as zf:
            nuspec = ElementTree.fromstring(zf.read(f"{nuget_id}.nuspec"))
            actual = (
                nuspec.findtext("./{*}metadata/{*}id"),
                nuspec.findtext("./{*}metadata/{*}version"),
            )
            if actual != (nuget_id, version):
                raise SystemExit(f"{nupkg.name}: unexpected nuspec {actual}")
            if zf.read("licenses/THIRD_PARTY_NOTICES.txt") != expected_notice:
                raise SystemExit(f"{nupkg.name}: missing or stale THIRD_PARTY_NOTICES.txt")
            native_member = f"runtimes/linux-arm64/native/{lib_name}"
            if native_member not in zf.namelist():
                raise SystemExit(f"{nupkg.name}: missing {native_member}")
            payload = zf.read(native_member)
            if payload[:4] != b"\x7fELF" or payload[4] != 2 or payload[5] != 1:
                raise SystemExit(f"{nupkg.name}:{native_member}: not 64-bit little-endian ELF")
            e_machine = struct.unpack_from("<H", payload, 18)[0]
            if e_machine != 183:  # EM_AARCH64
                raise SystemExit(f"{nupkg.name}:{native_member}: expected EM_AARCH64 (183), got {e_machine}")
            so_path = work_dir / lib_name
            so_path.write_bytes(payload)
            ver_out = subprocess.check_output(["readelf", "-V", str(so_path)], text=True)
            glibc_vers = [
                tuple(int(part) for part in m.group(1).split("."))
                for m in re.finditer(r"Name:\s+GLIBC_([0-9]+(?:\.[0-9]+)+)", ver_out)
            ]
            max_glibc = max(glibc_vers) if glibc_vers else ()
            if max_glibc and max_glibc > (2, 34):
                raise SystemExit(f"{nupkg.name}:{native_member}: exceeds GLIBC_2.34 ({max_glibc})")
            print(f"Verified {nupkg.name} -> {native_member} (EM_AARCH64, max GLIBC {'.'.join(map(str, max_glibc)) or 'none'})")

    unexpected = set(p for p in packages.rglob("*") if p.is_file()) - set(files)
    unexpected.discard(packages / "SHA256SUMS.txt")
    if unexpected:
        raise SystemExit(f"Unexpected files under {packages}: {sorted(str(p) for p in unexpected)}")

    sums_path = packages / "SHA256SUMS.txt"
    with sums_path.open("w", encoding="utf-8", newline="\n") as out:
        for artifact in sorted(files):
            digest = sha256(artifact.read_bytes()).hexdigest()
            out.write(f"{digest}  {artifact.relative_to(packages).as_posix()}\n")

print(f"Verified {len(files)} Linux ARM64 .NET 10.0.405 NuGet packages and AArch64 ELF payloads.")
PY
    (cd -- "$packages" && sha256sum --strict --check SHA256SUMS.txt)
}
m12_phase package-integrity "$stage/logs/package-integrity.txt" verify_dotnet_arm64_packages

provenance_toolchains=()
while IFS= read -r label; do
    provenance_toolchains+=(--toolchain "$label")
done < "$stage/logs/toolchains.txt"

channel=${OPENFOOD_VALIDATION_CHANNEL:-"GitHub Actions standard"}
python3 scripts/test/m12-evidence.py record --stage "$stage" --candidate "$candidate" --revision "$revision" \
    --channel "$channel" --target "linux-arm64-dotnet-10.0.405" "${provenance_toolchains[@]}"
python3 scripts/test/m12-evidence.py verify --stage "$stage" --candidate "$candidate" --revision "$revision" \
    --channel "$channel" --target "linux-arm64-dotnet-10.0.405"
printf 'PASS targeted Linux ARM64 .NET SDK %s validation.\n' "$m12_dotnet_sdk"
