#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
python=${PYTHON:-python3}
maturin=${MATURIN:-maturin}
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
    assert all(any(path.endswith(license) for path in files) for license in ('LICENSE-MIT', 'LICENSE-APACHE'))
    assert all('__pycache__' not in path and not path.endswith('.pyc') for path in files)
PY
cargo build --locked --release -p openfood-off-native -p openfood-usda-native
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)

(
    cd "$work"
    export PATH="$consumer"
    if command -v cargo >/dev/null || command -v rustc >/dev/null || command -v rustup >/dev/null; then
        printf '%s\n' 'Rust tooling must be absent from the wheel consumer PATH.' >&2
        exit 1
    fi
    "$consumer/python" -m pip install --no-index --find-links "$work/wheels" openfood
    OPENFOOD_OFF_LIBRARY="$target/release/libopenfood_off_native.so" \
    OPENFOOD_USDA_LIBRARY="$target/release/libopenfood_usda_native.so" \
        "$consumer/python" -m unittest discover -s "$root/packages/python/openfood/tests" -v
)
