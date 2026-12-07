#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/package/remap-rustflags.sh
root=$PWD
resolve_tool() {
    case "$1" in
        /*) printf '%s\n' "$1" ;;
        */*) printf '%s\n' "$root/$1" ;;
        *) printf '%s\n' "$1" ;;
    esac
}
python=$(resolve_tool "${PYTHON:-python3}")
maturin=$(resolve_tool "${MATURIN:-maturin}")
case "${1:-}" in
    ''|--providers) ;;
    *) printf 'Usage: %s [--providers]\n' "$0" >&2; exit 1 ;;
esac
if [[ $(uname -s) != Linux || $(uname -m) != x86_64 ]]; then
    printf '%s\n' 'This wheel check targets Linux x86_64.' >&2
    exit 1
fi
if [[ $("$maturin" --version) != 'maturin 1.10.2' ]]; then
    printf '%s\n' 'The Python wheel check uses maturin 1.10.2.' >&2
    exit 1
fi

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
"$python" -m venv "$work/venv"
consumer="$work/venv/bin"
mkdir -p "$work/wheels"
(
    cd packages/python/openfood
    "$maturin" build --locked --release --interpreter "$consumer/python" --out "$work/wheels"
)
"$python" - "$work/wheels" <<'PY'
from pathlib import Path
import sys
from zipfile import ZipFile

wheel, = Path(sys.argv[1]).glob('openfood-*.whl')
with ZipFile(wheel) as archive:
    files = archive.namelist()
    assert any(path.startswith('openfood/_native.') and path.endswith('.so') for path in files)
    assert all(any(path.endswith(license) for path in files) for license in ('LICENSE-MIT', 'LICENSE-APACHE', 'THIRD_PARTY_NOTICES.txt'))
    assert all('__pycache__' not in path and not path.endswith('.pyc') for path in files)
PY
cargo build --locked --release -p openfood-off-native -p openfood-usda-native
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
off_library="$target/release/libopenfood_off_native.so"
usda_library="$target/release/libopenfood_usda_native.so"

(
    cd "$work"
    export PATH="$consumer"
    if command -v cargo >/dev/null || command -v rustc >/dev/null || command -v rustup >/dev/null; then
        printf '%s\n' 'Rust tooling must be absent from the wheel consumer PATH.' >&2
        exit 1
    fi
    "$consumer/python" -m pip install --no-index --find-links "$work/wheels" openfood
    OPENFOOD_OFF_LIBRARY="$off_library" OPENFOOD_USDA_LIBRARY="$usda_library" \
        "$consumer/python" -m unittest discover -s "$root/packages/python/openfood/tests" -v
    pantry=$("$consumer/python" "$root/examples/python/pantry.py")
    if [[ $pantry != 'Rolled oats (pantry)' ]]; then
        printf 'Unexpected pantry search output: %s\n' "$pantry" >&2
        exit 1
    fi
)

retain_wheels() {
    if [[ -n ${OPENFOOD_VERIFIED_ARCHIVES:-} ]]; then
        mkdir -p -- "$OPENFOOD_VERIFIED_ARCHIVES"
        cp -- "$work/wheels/"*.whl "$OPENFOOD_VERIFIED_ARCHIVES/"
    fi
}

if [[ ${1:-} != --providers ]]; then
    retain_wheels
    exit 0
fi

build_python=$(resolve_tool "${BUILD_PYTHON:-$python}")
auditwheel=$(resolve_tool "${AUDITWHEEL:-auditwheel}")
mkdir -p "$work/staging" "$work/raw-wheels"
for provider in off usda; do
    package="$work/staging/openfood-$provider"
    lib="$target/release/libopenfood_${provider}_native.so"
    cp -R "packages/python/openfood-$provider" "$package"
    mkdir -p "$package/openfood_$provider/_native"
    cp "$lib" "$package/openfood_$provider/_native/"
    "$build_python" -m pip wheel --no-index --no-deps --no-build-isolation \
        --wheel-dir "$work/raw-wheels" "$package"
    "$auditwheel" repair --plat manylinux_2_34_x86_64 --wheel-dir "$work/wheels" \
        "$work/raw-wheels/openfood_${provider}-"*.whl
done

"$python" - "$work/wheels" <<'PY'
from email.parser import BytesParser
from pathlib import Path
import sys
from zipfile import ZipFile

directory = Path(sys.argv[1])
for provider in ('off', 'usda'):
    module = f'openfood_{provider}'
    wheel, = directory.glob(f'{module}-*.whl')
    with ZipFile(wheel) as archive:
        files = archive.namelist()
        wheel_metadata, = (path for path in files if path.endswith('.dist-info/WHEEL'))
        metadata, = (path for path in files if path.endswith('.dist-info/METADATA'))
        headers = BytesParser().parsebytes(archive.read(wheel_metadata))
        assert headers['Root-Is-Purelib'] == 'false'
        assert 'py3-none-manylinux_2_34_x86_64' in headers.get_all('Tag')
        requirements = BytesParser().parsebytes(archive.read(metadata))
        assert requirements.get_all('Requires-Dist') == ['openfood<0.2,>=0.1']
        assert f'{module}/_native/lib{module}_native.so' in files
        assert f'{module}/py.typed' in files
        assert all(any(path.endswith(license) for path in files) for license in ('LICENSE-MIT', 'LICENSE-APACHE', 'THIRD_PARTY_NOTICES.txt'))
        assert all('__pycache__' not in path and not path.endswith('.pyc') for path in files)
        assert all(path.startswith((f'{module}/', f'{module}-', f'{module}.libs/')) for path in files)
PY

for provider in off usda; do
    "$python" -m venv "$work/$provider"
    (
        cd "$work"
        export PATH="$work/$provider/bin"
        if command -v cargo >/dev/null || command -v rustc >/dev/null || command -v rustup >/dev/null; then
            printf '%s\n' 'Rust tooling must be absent from the wheel consumer PATH.' >&2
            exit 1
        fi
        python -m pip install --no-index --find-links "$work/wheels" "openfood-$provider"
        python -m pip check
        python "$root/packages/python/tests/provider_wheels.py" "$provider"
        if [[ $provider == usda ]]; then
            python -m pip install --no-index --find-links "$work/wheels" openfood-off
            python -m pip check
            python "$root/packages/python/tests/provider_wheels.py" both
        fi
    )
done

# Exercise the exact provider libraries installed from the wheels with the
# existing deterministic HTTP transport fixture and real provider C ABI.
installed="$work/usda/bin/python"
OPENFOOD_OFF_LIBRARY=$("$installed" -c 'from openfood_off import OpenFoodFactsProvider; print(OpenFoodFactsProvider(user_agent="OpenFood fixture/0.1 (contact@example.invalid)").library_path)') \
OPENFOOD_USDA_LIBRARY=$("$installed" -c 'from openfood_usda import UsdaProvider; print(UsdaProvider.with_proxy(base_url="https://127.0.0.1/fdc/v1").library_path)') \
    cargo test --locked -p openfood-provider-native --test libraries -- --ignored

retain_wheels
