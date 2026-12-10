#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/package/remap-rustflags.sh
source scripts/package/new-output-directory.sh
if [[ $# != 1 ]]; then
    printf 'Usage: %s <new-output-directory>\n' "$0" >&2
    exit 2
fi

resolve_tool() {
    case "$1" in
        /*) printf '%s\n' "$1" ;;
        */*) printf '%s\n' "$PWD/$1" ;;
        *) printf '%s\n' "$1" ;;
    esac
}
python=$(resolve_tool "${PYTHON:-python3}")
build_python=$(resolve_tool "${BUILD_PYTHON:-$python}")
maturin=$(resolve_tool "${MATURIN:-maturin}")

openfood_new_output_directory "$1"
output=$(cd -- "$1" && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

mkdir -p "$work/wheels" "$work/raw-wheels" "$work/staging"
(
    cd packages/python/openfood
    "$maturin" build --locked --release --interpreter "$python" --out "$output"
)

cargo build --locked --release -p openfood-off-native -p openfood-usda-native
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
case "$(uname -s)" in
    Linux) prefix=lib; suffix=so ;;
    Darwin) prefix=lib; suffix=dylib ;;
    MINGW*|MSYS*|CYGWIN*) prefix=; suffix=dll ;;
    *) printf '%s\n' 'Unsupported Python packaging host.' >&2; exit 1 ;;
esac

for provider in off usda; do
    package="$work/staging/openfood-$provider"
    lib="$target/release/${prefix}openfood_${provider}_native.$suffix"
    cp -R "packages/python/openfood-$provider" "$package"
    mkdir -p "$package/openfood_$provider/_native"
    cp "$lib" "$package/openfood_$provider/_native/"
    "$build_python" -m pip wheel --no-index --no-deps --no-build-isolation \
        --wheel-dir "$work/raw-wheels" "$package"
done

if [[ $(uname -s) == Linux ]] && command -v "${AUDITWHEEL:-auditwheel}" >/dev/null 2>&1; then
    auditwheel=$(resolve_tool "${AUDITWHEEL:-auditwheel}")
    plat=${OPENFOOD_AUDITWHEEL_PLAT:-manylinux_2_34_$(uname -m)}
    for whl in "$work/raw-wheels/"*.whl; do
        "$auditwheel" repair --plat "$plat" --wheel-dir "$output" "$whl"
    done
else
    cp "$work/raw-wheels/"*.whl "$output/"
fi
