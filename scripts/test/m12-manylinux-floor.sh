#!/usr/bin/env bash
set -euo pipefail

# Verify exact retrieved Linux x86_64 or aarch64 Python wheels inside
# digest-pinned PyPA manylinux_2_34 (glibc 2.34) container root filesystems.

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
if [[ $# -lt 2 || $# -gt 4 ]]; then
    printf 'Usage: %s <x86_64|aarch64> <verified-stage-directory> [report-path] [candidate-sha]\n' "$0" >&2
    exit 2
fi

arch=$1
stage=$(cd -- "$2" && pwd)
report=${3:-}
candidate=${4:-889102a62f838f32af3b6c6c3d2f483ca69e2be6}

case "$arch" in
    x86_64)
        image='quay.io/pypa/manylinux_2_34_x86_64@sha256:022042a7dbcc4050204697f37ca473b7196606c57946e32d88b04011afec4e8d'
        target_label='linux-x64'
        ;;
    aarch64)
        image='quay.io/pypa/manylinux_2_34_aarch64@sha256:e23618cb8640de1f505de4f7db58c2b0dd6eb5268340c51190d17d33a46d3254'
        target_label='linux-arm64'
        ;;
    *)
        printf 'Unsupported manylinux_2_34 architecture: %s\n' "$arch" >&2
        exit 2
        ;;
esac

python3 scripts/test/m12-evidence.py verify --stage "$stage" --candidate "$candidate"

wheels_dir="$stage/packages/python"
test -d "$wheels_dir"
host_arch=$(uname -m)

inner_script=$(cat <<'SH'
set -euo pipefail
py=/opt/python/cp310-cp310/bin/python
echo "uname_m=$(uname -m)"
echo "glibc=$(getconf GNU_LIBC_VERSION)"
echo "python_version=$("$py" -c 'import platform; print(platform.python_version())')"
echo "python_machine=$("$py" -c 'import platform; print(platform.machine())')"

work=/tmp/m12-manylinux-work
rm -rf -- "$work"
mkdir -p "$work"

"$py" - "$WHEELS_DIR" <<'PY'
from pathlib import Path
import sys
from zipfile import ZipFile

wheels = sorted(Path(sys.argv[1]).glob("*.whl"))
if len(wheels) != 3:
    raise SystemExit(f"Expected 3 wheels, found {len(wheels)}")
for whl in wheels:
    with ZipFile(whl) as zf:
        wheel_meta = [n for n in zf.namelist() if n.endswith(".dist-info/WHEEL")][0]
        tags = [l.split(": ", 1)[1].strip() for l in zf.read(wheel_meta).decode().splitlines() if l.startswith("Tag: ")]
        print(f"wheel_tag={whl.name}:{','.join(tags)}")
PY

openfood_whl=$(ls "$WHEELS_DIR"/openfood-0.1.0-*.whl)
off_whl=$(ls "$WHEELS_DIR"/openfood_off-0.1.0-*.whl)
usda_whl=$(ls "$WHEELS_DIR"/openfood_usda-0.1.0-*.whl)

make_venv() {
    local name=$1; shift
    "$py" -m venv "$work/$name"
    "$work/$name/bin/pip" install --quiet --no-index --no-deps "$@"
}

# 1. Core-only Pantry example
make_venv core "$openfood_whl"
"$work/core/bin/python" "$REPO_DIR/examples/python/pantry.py" | tee "$work/pantry.out"
grep -Fxq 'Rolled oats (pantry)' "$work/pantry.out"
echo "PASS core-only Pantry example"

# 2. OFF-only installed provider wheel
make_venv off "$openfood_whl" "$off_whl"
"$work/off/bin/python" "$REPO_DIR/packages/python/tests/provider_wheels.py" off

# 3. USDA-only installed provider wheel
make_venv usda "$openfood_whl" "$usda_whl"
"$work/usda/bin/python" "$REPO_DIR/packages/python/tests/provider_wheels.py" usda

# 4. Combined installed wheels + full unit test suite (including installed-wheel shutdown)
make_venv both "$openfood_whl" "$off_whl" "$usda_whl"
"$work/both/bin/python" "$REPO_DIR/packages/python/tests/provider_wheels.py" both
off_lib=$("$work/both/bin/python" -c "from openfood_off import OpenFoodFactsProvider; print(OpenFoodFactsProvider(user_agent='OpenFood Fixture/0.1 (contact@example.invalid)').library_path)")
usda_lib=$("$work/both/bin/python" -c "from openfood_usda import UsdaProvider; print(UsdaProvider.with_proxy(base_url='https://127.0.0.1/fdc/v1').library_path)")
(
    cd -- "$REPO_DIR"
    OPENFOOD_OFF_LIBRARY="$off_lib" OPENFOOD_USDA_LIBRARY="$usda_lib" \
        "$work/both/bin/python" -m unittest discover -s packages/python/openfood/tests -v
)
echo "PASS manylinux_2_34 glibc 2.34 wheel verification"
SH
)

out_file=$(mktemp)
trap 'rm -f -- "$out_file"' EXIT

{
    printf 'image=%s\n' "$image"
    printf 'target=%s\n' "$target_label"
    printf 'candidate=%s\n' "$candidate"
    printf 'host_arch=%s\n' "$host_arch"
    if [[ $host_arch == "$arch" ]]; then
        printf 'execution_mode=native-docker\n'
        docker run --rm \
            -v "$root:/repo:ro" \
            -v "$wheels_dir:/wheels:ro" \
            -e REPO_DIR=/repo \
            -e WHEELS_DIR=/wheels \
            "$image" \
            bash -euo pipefail -c "$inner_script"
    elif [[ $arch == aarch64 && -x /usr/bin/qemu-aarch64 ]]; then
        printf 'execution_mode=qemu-aarch64-user-rootfs\n'
        rootfs_work=$(mktemp -d)
        cid=''
        trap 'if [[ -n $cid ]]; then docker rm -f "$cid" >/dev/null 2>&1 || true; fi; chmod -R u+w "$rootfs_work" 2>/dev/null || true; rm -rf -- "$rootfs_work"' EXIT
        cid=$(docker create --platform linux/arm64 "$image" /bin/true)
        docker export "$cid" | tar -xf - -C "$rootfs_work"
        docker rm -f "$cid" >/dev/null 2>&1 || true
        mkdir -p "$rootfs_work/repo" "$rootfs_work/wheels" "$rootfs_work/tmp"
        cp -R "$root/examples" "$root/packages" "$root/tests" "$rootfs_work/repo/"
        cp "$wheels_dir/"*.whl "$rootfs_work/wheels/"
        py_home=$(echo "$rootfs_work"/opt/_internal/cpython-3.10.*)
        py_bin="$py_home/bin/python3.10"
        test -x "$py_bin"
        # Execute directly with qemu-aarch64 -L "$rootfs_work" against the exact glibc 2.34 rootfs.
        echo "glibc=$(/usr/bin/qemu-aarch64 -L "$rootfs_work" "$rootfs_work/usr/bin/getconf" GNU_LIBC_VERSION)"
        /usr/bin/qemu-aarch64 -L "$rootfs_work" -E "PYTHONHOME=$py_home" -E "HOME=$rootfs_work/tmp" -E "TMPDIR=$rootfs_work/tmp" \
            "$py_bin" - "$rootfs_work" <<'PY'
from pathlib import Path
import platform
import sys
from zipfile import ZipFile

rootfs = Path(sys.argv[1])
wheels_dir = rootfs / "wheels"
print(f"uname_m={platform.machine()}")
print(f"python_version={platform.python_version()}")
print(f"python_machine={platform.machine()}")

wheels = sorted(wheels_dir.glob("*.whl"))
assert len(wheels) == 3, f"Expected 3 wheels, found {len(wheels)}"
for whl in wheels:
    with ZipFile(whl) as zf:
        wheel_meta = [n for n in zf.namelist() if n.endswith(".dist-info/WHEEL")][0]
        tags = [l.split(": ", 1)[1].strip() for l in zf.read(wheel_meta).decode().splitlines() if l.startswith("Tag: ")]
        print(f"wheel_tag={whl.name}:{','.join(tags)}")
PY
        # Run each of the 4 isolated consumer environments as separate qemu-aarch64 processes!
        for mode in core off usda both; do
            env_dir="$rootfs_work/tmp/site-$mode"
            mkdir -p "$env_dir"
            python3 - "$env_dir" "$wheels_dir" "$mode" <<'PY'
from pathlib import Path
import sys
from zipfile import ZipFile

dest, wdir, mode = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
whls = [next(wdir.glob("openfood-0.1.0-*.whl"))]
if mode in ("off", "both"):
    whls.append(next(wdir.glob("openfood_off-0.1.0-*.whl")))
if mode in ("usda", "both"):
    whls.append(next(wdir.glob("openfood_usda-0.1.0-*.whl")))
for w in whls:
    with ZipFile(w) as zf:
        zf.extractall(dest)
PY
        done

        echo "--- 1. Core-only Pantry example (aarch64 glibc 2.34) ---"
        /usr/bin/qemu-aarch64 -L "$rootfs_work" -E "PYTHONHOME=$py_home" -E "PYTHONPATH=$rootfs_work/tmp/site-core" -E "HOME=$rootfs_work/tmp" \
            "$py_bin" "$rootfs_work/repo/examples/python/pantry.py" | tee "$rootfs_work/tmp/pantry.out"
        grep -Fxq 'Rolled oats (pantry)' "$rootfs_work/tmp/pantry.out"
        echo "PASS core-only Pantry example"

        echo "--- 2. OFF-only provider wheel (aarch64 glibc 2.34) ---"
        /usr/bin/qemu-aarch64 -L "$rootfs_work" -E "PYTHONHOME=$py_home" -E "PYTHONPATH=$rootfs_work/tmp/site-off" -E "HOME=$rootfs_work/tmp" \
            "$py_bin" "$rootfs_work/repo/packages/python/tests/provider_wheels.py" off

        echo "--- 3. USDA-only provider wheel (aarch64 glibc 2.34) ---"
        /usr/bin/qemu-aarch64 -L "$rootfs_work" -E "PYTHONHOME=$py_home" -E "PYTHONPATH=$rootfs_work/tmp/site-usda" -E "HOME=$rootfs_work/tmp" \
            "$py_bin" "$rootfs_work/repo/packages/python/tests/provider_wheels.py" usda

        echo "--- 4. Combined provider wheels + unit tests (aarch64 glibc 2.34) ---"
        /usr/bin/qemu-aarch64 -L "$rootfs_work" -E "PYTHONHOME=$py_home" -E "PYTHONPATH=$rootfs_work/tmp/site-both" -E "HOME=$rootfs_work/tmp" \
            "$py_bin" "$rootfs_work/repo/packages/python/tests/provider_wheels.py" both
        off_lib=$(/usr/bin/qemu-aarch64 -L "$rootfs_work" -E "PYTHONHOME=$py_home" -E "PYTHONPATH=$rootfs_work/tmp/site-both" -E "HOME=$rootfs_work/tmp" \
            "$py_bin" -c "from openfood_off import OpenFoodFactsProvider; print(OpenFoodFactsProvider(user_agent='OpenFood Fixture/0.1 (contact@example.invalid)').library_path)")
        usda_lib=$(/usr/bin/qemu-aarch64 -L "$rootfs_work" -E "PYTHONHOME=$py_home" -E "PYTHONPATH=$rootfs_work/tmp/site-both" -E "HOME=$rootfs_work/tmp" \
            "$py_bin" -c "from openfood_usda import UsdaProvider; print(UsdaProvider.with_proxy(base_url='https://127.0.0.1/fdc/v1').library_path)")
        # Provide a host-executable qemu-aarch64 wrapper for child subprocess.run([sys.executable, ...])
        # tests (test_diagnostics and test_installed_wheel_shutdown) when binfmt_misc is not registered.
        cat > "$rootfs_work/tmp/qemu-python3" <<SH
#!/bin/sh
exec /usr/bin/qemu-aarch64 -L "$rootfs_work" -E "PYTHONHOME=$py_home" "$py_bin" "\$@"
SH
        chmod +x "$rootfs_work/tmp/qemu-python3"
        cat > "$rootfs_work/tmp/site-both/sitecustomize.py" <<PY
import sys
sys.executable = "$rootfs_work/tmp/qemu-python3"
PY
        (
            cd -- "$rootfs_work/repo"
            /usr/bin/qemu-aarch64 -L "$rootfs_work" -E "PYTHONHOME=$py_home" -E "PYTHONPATH=$rootfs_work/tmp/site-both" -E "HOME=$rootfs_work/tmp" \
                -E "OPENFOOD_OFF_LIBRARY=$off_lib" -E "OPENFOOD_USDA_LIBRARY=$usda_lib" \
                "$py_bin" -m unittest discover -s packages/python/openfood/tests -v
        )
        echo "PASS manylinux_2_34 glibc 2.34 wheel verification (aarch64 via qemu-aarch64 user rootfs)"
    else
        printf 'Cannot execute %s container on %s host without qemu-aarch64.\n' "$arch" "$host_arch" >&2
        exit 2
    fi
} 2>&1 | tee "$out_file"

if [[ -n $report ]]; then
    mkdir -p "$(dirname -- "$report")"
    cp -- "$out_file" "$report"
fi
