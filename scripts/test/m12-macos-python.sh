#!/usr/bin/env bash
set -euo pipefail

# Build, verify, and seal native macOS Python wheels with explicit single-arch
# macosx_13_0_<arch> tags matching their Mach-O LC_BUILD_VERSION minos=13.0.0 payloads.

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
source scripts/package/new-output-directory.sh
source scripts/test/m12-tools.sh
source scripts/test/m12-phases.sh

if [[ $# -lt 1 || $# -gt 2 || $(uname -s) != Darwin ]]; then
    printf 'Usage on macOS: %s <new-stage-dir> [candidate-sha]\n' "$0" >&2
    exit 2
fi

arch=$(uname -m)
if [[ $(sysctl -in sysctl.proc_translated 2>/dev/null || printf '0') == 1 ]]; then
    printf '%s\n' 'Translated Rosetta execution cannot satisfy native macOS validation.' >&2
    exit 2
fi
case "$arch" in
    arm64) rust_arch=aarch64 ;;
    x86_64) rust_arch=x86_64 ;;
    *) printf 'Unsupported macOS architecture: %s\n' "$arch" >&2; exit 2 ;;
esac

candidate=${2:-b75a98ca416cdd6f2a08734ccca20b966de5b7c2}
revision=${OPENFOOD_VALIDATION_REVISION:-${GITHUB_SHA:-$(git rev-parse HEAD)}}
test "$(git rev-parse HEAD)" = "$revision"
test -z "$(git status --porcelain)"
git merge-base --is-ancestor "$candidate" "$revision"
if ! git diff --quiet "$candidate" HEAD -- Cargo.toml Cargo.lock rust-toolchain.toml \
    LICENSE-MIT LICENSE-APACHE THIRD_PARTY_NOTICES.txt crates bindings \
    packages ':(exclude,glob)packages/**/tests/**'; then
    printf '%s\n' 'The SDK sources, dependency lock or licenses differ from the accepted candidate.' >&2
    exit 1
fi

stage=$1
openfood_new_output_directory "$stage"
stage=$(cd -- "$stage" && pwd)
mkdir -p "$stage/logs" "$stage/packages"
export M12_PHASE_TIMINGS="$stage/phase-timings.tsv"
export MACOSX_DEPLOYMENT_TARGET=13.0
export CARGO_INCREMENTAL=0
export CARGO_PROFILE_DEV_DEBUG=0 CARGO_PROFILE_TEST_DEBUG=0
export RUSTUP_TOOLCHAIN=1.96.0
export PATH="${CARGO_HOME:-$HOME/.cargo}/bin:$PATH"

rustup toolchain install 1.96.0 --profile minimal
[[ $(rustc --print host-tuple) == "$rust_arch-apple-darwin" ]]

tools=$(mktemp -d)
cleanup() {
    if [[ ${GITHUB_ACTIONS:-} != true ]]; then
        rm -rf -- "$tools"
    fi
}
trap cleanup EXIT

python3 -m venv "$tools/python"
export PYTHON="$tools/python/bin/python"
export BUILD_PYTHON="$PYTHON"
export HOST_PYTHON="$PYTHON"
export PYO3_PYTHON="$PYTHON"
export MATURIN="$tools/python/bin/maturin"
"$PYTHON" -m pip install --disable-pip-version-check maturin==1.10.2 setuptools==80.9.0 wheel==0.45.1

"$PYTHON" - "$arch" <<'PY'
import platform, sys
if sys.version_info[:2] != (3, 10) or platform.machine() != sys.argv[1]:
    raise SystemExit(f"Unexpected Python runtime: {platform.python_version()} on {platform.machine()}")
PY

m12_phase python-packaging "$stage/logs/python-packaging.txt" bash scripts/package/python.sh "$stage/packages/python"
m12_phase python "$stage/logs/python.txt" "$PYTHON" scripts/test/m12-installed.py python "$stage/packages/python"

verify_python_wheels() {
    local expected_tag="macosx_13_0_${arch}"
    "$PYTHON" - "$stage/packages/python" "$arch" "$expected_tag" <<'PY'
from hashlib import sha256
from pathlib import Path
import subprocess, sys, tempfile, zipfile

pkg_dir = Path(sys.argv[1])
arch = sys.argv[2]
expected_tag = sys.argv[3]
whls = sorted(pkg_dir.glob("*.whl"))
if len(whls) != 3:
    raise SystemExit(f"Expected 3 wheels, found {len(whls)}: {[w.name for w in whls]}")

lines = []
with tempfile.TemporaryDirectory() as td:
    for whl in whls:
        if "universal2" in whl.name or not whl.name.endswith(f"-{expected_tag}.whl"):
            raise SystemExit(f"Unexpected wheel tag: {whl.name} (expected {expected_tag})")
        with zipfile.ZipFile(whl) as zf:
            wheel_meta = [n for n in zf.namelist() if n.endswith(".dist-info/WHEEL")]
            if len(wheel_meta) != 1:
                raise SystemExit(f"{whl.name}: missing WHEEL metadata")
            meta_txt = zf.read(wheel_meta[0]).decode("utf-8")
            if f"-{expected_tag}" not in meta_txt or "universal2" in meta_txt:
                raise SystemExit(f"{whl.name}: invalid WHEEL Tag metadata:\n{meta_txt}")
            binaries = [n for n in zf.namelist() if n.endswith((".so", ".dylib"))]
            if len(binaries) != 1:
                raise SystemExit(f"{whl.name}: expected 1 native Mach-O binary, found {binaries}")
            extracted = Path(td) / Path(binaries[0]).name
            extracted.write_bytes(zf.read(binaries[0]))
            lipo_out = subprocess.check_output(["lipo", "-archs", str(extracted)], text=True).strip()
            if lipo_out != arch:
                raise SystemExit(f"{whl.name}: expected single-arch {arch}, got {lipo_out!r}")
            otool_out = subprocess.check_output(["otool", "-l", str(extracted)], text=True)
            if "minos 13.0" not in otool_out:
                raise SystemExit(f"{whl.name}: missing minos 13.0 in LC_BUILD_VERSION")
            print(f"Verified {whl.name}: arch={lipo_out}, minos=13.0")
        lines.append(f"{sha256(whl.read_bytes()).hexdigest()}  python/{whl.name}\n")

(pkg_dir.parent / "SHA256SUMS.txt").write_text("".join(lines), encoding="utf-8")
PY
    (cd -- "$stage/packages" && shasum -a 256 -c SHA256SUMS.txt)
}
m12_phase package-integrity "$stage/logs/package-integrity.txt" verify_python_wheels

py_ver=$("$PYTHON" -c 'import platform; print(platform.python_version())')
rust_ver=$(rustc --version | cut -d' ' -f2)
xcode_ver=$(xcodebuild -version | sed -n '1p')
unset M12_PHASE_TIMINGS
"$PYTHON" scripts/test/m12-evidence.py record \
    --stage "$stage" \
    --candidate "$candidate" \
    --revision "$revision" \
    --channel "GitHub-Actions" \
    --target "apple-python-${arch}" \
    --toolchain "$xcode_ver" \
    --toolchain "Rust ${rust_ver} ${rust_arch}-apple-darwin" \
    --toolchain "CPython ${py_ver} ${arch}"
"$PYTHON" scripts/test/m12-evidence.py verify \
    --stage "$stage" \
    --candidate "$candidate" \
    --revision "$revision" \
    --channel "GitHub-Actions" \
    --target "apple-python-${arch}"
