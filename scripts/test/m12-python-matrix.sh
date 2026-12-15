#!/usr/bin/env bash
set -euo pipefail

# Build, verify, and seal multi-CPython ABI openfood wheels (e.g. cp310..cp314)
# alongside the CPython-version-independent py3-none provider wheels on candidate b75a98ca.

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
source scripts/package/remap-rustflags.sh
source scripts/package/new-output-directory.sh
source scripts/test/m12-phases.sh

if [[ $# -lt 3 ]]; then
    printf 'Usage: %s <new-stage-dir> <candidate-sha> <python-exe> [<python-exe> ...]\n' "$0" >&2
    exit 2
fi

stage=$1
candidate=$2
shift 2
pythons=("$@")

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

openfood_new_output_directory "$stage"
stage=$(cd -- "$stage" && pwd)
mkdir -p "$stage/logs" "$stage/packages/python"
export M12_PHASE_TIMINGS="$stage/phase-timings.tsv"
export CARGO_INCREMENTAL=0
export CARGO_PROFILE_DEV_DEBUG=0 CARGO_PROFILE_TEST_DEBUG=0

os_name=$(uname -s)
arch=$(uname -m)
case "$os_name" in
    Linux)
        prefix=lib; suffix=so
        target_label="python-matrix-linux-$( [[ $arch == aarch64 ]] && printf arm64 || printf x64 )"
        ;;
    Darwin)
        prefix=lib; suffix=dylib
        export MACOSX_DEPLOYMENT_TARGET=13.0
        target_label="python-matrix-osx-${arch}"
        ;;
    MINGW*|MSYS*|CYGWIN*)
        prefix=; suffix=dll
        case "${PROCESSOR_ARCHITEW6432:-${PROCESSOR_ARCHITECTURE:-$arch}}" in
            ARM64|aarch64) target_label="python-matrix-win-arm64" ;;
            *) target_label="python-matrix-win-x64" ;;
        esac
        ;;
    *) printf 'Unsupported host OS: %s\n' "$os_name" >&2; exit 2 ;;
esac

native_path() {
    if [[ $os_name == MINGW* || $os_name == MSYS* || $os_name == CYGWIN* ]]; then
        cygpath -am -- "$1"
    else
        printf '%s\n' "$1"
    fi
}

work=$(mktemp -d)
cleanup() {
    if [[ ${GITHUB_ACTIONS:-} != true ]]; then
        rm -rf -- "$work"
    fi
}
trap cleanup EXIT

# Build tool venv using the first interpreter (or HOST_PYTHON on Windows ARM64 if set)
tool_base=${HOST_PYTHON:-${pythons[0]}}
"$tool_base" -m venv "$(native_path "$work/build-venv")"
if [[ $os_name == MINGW* || $os_name == MSYS* || $os_name == CYGWIN* ]]; then
    tool_py="$work/build-venv/Scripts/python.exe"
    tool_maturin="$work/build-venv/Scripts/maturin.exe"
else
    tool_py="$work/build-venv/bin/python"
    tool_maturin="$work/build-venv/bin/maturin"
fi

pkgs=(maturin==1.10.2 setuptools==80.9.0 wheel==0.45.1)
if [[ $os_name == Linux ]]; then
    pkgs+=(auditwheel patchelf)
fi
"$tool_py" -m pip install --disable-pip-version-check "${pkgs[@]}"

# 1. Build independent provider wheels ONCE (py3-none-<platform>.whl)
build_providers() {
    cargo build --locked --release -p openfood-off-native -p openfood-usda-native
    local target_dir
    target_dir=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
    mkdir -p "$work/raw-providers" "$work/staging"

    local pip_plat_args=()
    if [[ $os_name == Darwin ]]; then
        pip_plat_args=(--config-settings="--build-option=--plat-name=macosx_13_0_${arch}")
    fi

    for provider in off usda; do
        local pkg="$work/staging/openfood-$provider"
        cp -R "packages/python/openfood-$provider" "$pkg"
        mkdir -p "$pkg/openfood_$provider/_native"
        cp "$target_dir/release/${prefix}openfood_${provider}_native.$suffix" "$pkg/openfood_$provider/_native/"
        "$tool_py" -m pip wheel --no-index --no-deps --no-build-isolation \
            "${pip_plat_args[@]}" \
            --wheel-dir "$(native_path "$work/raw-providers")" "$(native_path "$pkg")"
    done

    if [[ $os_name == Linux ]]; then
        local plat="manylinux_2_34_${arch}"
        for whl in "$work/raw-providers/"*.whl; do
            "$work/build-venv/bin/auditwheel" repair --plat "$plat" --wheel-dir "$stage/packages/python" "$whl"
        done
    else
        cp "$work/raw-providers/"*.whl "$stage/packages/python/"
    fi
}
m12_phase provider-wheels "$stage/logs/provider-wheels.txt" build_providers

# 2. Build & test openfood wheel for every requested CPython ABI version
toolchains=("Rust $(rustc --version | cut -d' ' -f2) $(rustc --print host-tuple)")
for py in "${pythons[@]}"; do
    ver=$("$py" -c 'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")')
    full_ver=$("$py" -c 'import platform; print(platform.python_version())')
    py_arch=$("$py" -c 'import platform; print(platform.machine())')
    toolchains+=("CPython ${full_ver} ${py_arch}")
    ver_dir="$work/cp-${ver}"
    mkdir -p "$ver_dir/wheelhouse"

    build_core_for_py() {
        (
            cd packages/python/openfood
            "$tool_maturin" build --locked --release --interpreter "$py" --out "$(native_path "$ver_dir/wheelhouse")"
        )
        cp "$ver_dir/wheelhouse/"openfood-0.1.0-*.whl "$stage/packages/python/"
        cp "$stage/packages/python/"openfood_off-0.1.0-*.whl "$ver_dir/wheelhouse/"
        cp "$stage/packages/python/"openfood_usda-0.1.0-*.whl "$ver_dir/wheelhouse/"
    }
    m12_phase "build-py${ver}" "$stage/logs/build-py${ver}.txt" build_core_for_py

    test_core_for_py() {
        "$py" scripts/test/m12-installed.py python "$(native_path "$ver_dir/wheelhouse")"
    }
    m12_phase "test-py${ver}" "$stage/logs/test-py${ver}.txt" test_core_for_py
done

# 3. Verify all wheels (notices, tags, macOS single-arch minos=13.0, SHA256SUMS.txt)
verify_matrix() {
    "$tool_py" - "$(native_path "$stage/packages/python")" "$os_name" "$arch" "${#pythons[@]}" <<'PY'
from hashlib import sha256
from pathlib import Path
import subprocess, sys, tempfile, zipfile

pkg_dir = Path(sys.argv[1])
os_name, arch, expected_core = sys.argv[2], sys.argv[3], int(sys.argv[4])
expected_notice = Path("THIRD_PARTY_NOTICES.txt").read_bytes()
whls = sorted(pkg_dir.glob("*.whl"))
core_whls = [w for w in whls if w.name.startswith("openfood-0.1.0-")]
prov_whls = [w for w in whls if w.name.startswith(("openfood_off-0.1.0-", "openfood_usda-0.1.0-"))]
if len(core_whls) != expected_core or len(prov_whls) != 2:
    raise SystemExit(f"Expected {expected_core} core + 2 provider wheels, got {len(core_whls)} + {len(prov_whls)}")

lines = []
with tempfile.TemporaryDirectory() as td:
    for whl in whls:
        if os_name == "Darwin":
            expected_tag = f"macosx_13_0_{arch}"
            if "universal2" in whl.name or not whl.name.endswith(f"-{expected_tag}.whl"):
                raise SystemExit(f"Invalid macOS wheel tag: {whl.name}")
        elif os_name == "Linux":
            expected_tag = f"manylinux_2_34_{arch}"
            if not whl.name.endswith(f"-{expected_tag}.whl"):
                raise SystemExit(f"Invalid Linux wheel tag: {whl.name}")
        with zipfile.ZipFile(whl) as zf:
            notice_entries = [n for n in zf.namelist() if n.endswith("/THIRD_PARTY_NOTICES.txt")]
            if len(notice_entries) != 1 or zf.read(notice_entries[0]) != expected_notice:
                raise SystemExit(f"{whl.name}: missing or mismatched THIRD_PARTY_NOTICES.txt")
            if os_name == "Darwin":
                bins = [n for n in zf.namelist() if n.endswith((".so", ".dylib"))]
                if len(bins) != 1:
                    raise SystemExit(f"{whl.name}: expected 1 Mach-O binary, found {bins}")
                out_bin = Path(td) / Path(bins[0]).name
                out_bin.write_bytes(zf.read(bins[0]))
                archs = subprocess.check_output(["lipo", "-archs", str(out_bin)], text=True).strip()
                if archs != arch:
                    raise SystemExit(f"{whl.name}: expected {arch}, got {archs!r}")
                otool = subprocess.check_output(["otool", "-l", str(out_bin)], text=True)
                if "minos 13.0" not in otool:
                    raise SystemExit(f"{whl.name}: missing minos 13.0")
        lines.append(f"{sha256(whl.read_bytes()).hexdigest()}  python/{whl.name}\n")
        print(f"Verified {whl.name}")

(pkg_dir.parent / "SHA256SUMS.txt").write_text("".join(lines), encoding="utf-8")
PY
    (cd -- "$stage/packages" && "$tool_py" -c '
from hashlib import sha256
from pathlib import Path
for line in Path("SHA256SUMS.txt").read_text().splitlines():
    h, rel = line.split("  ", 1)
    assert sha256(Path(rel).read_bytes()).hexdigest() == h, rel
print("SHA256SUMS.txt OK")
')
}
m12_phase package-integrity "$stage/logs/package-integrity.txt" verify_matrix

tc_args=()
for tc in "${toolchains[@]}"; do
    tc_args+=(--toolchain "$tc")
done
unset M12_PHASE_TIMINGS
"$tool_py" scripts/test/m12-evidence.py record \
    --stage "$(native_path "$stage")" \
    --candidate "$candidate" \
    --revision "$revision" \
    --channel "GitHub Actions standard" \
    --target "$target_label" \
    "${tc_args[@]}"
"$tool_py" scripts/test/m12-evidence.py verify \
    --stage "$(native_path "$stage")" \
    --candidate "$candidate" \
    --revision "$revision" \
    --channel "GitHub Actions standard" \
    --target "$target_label"
