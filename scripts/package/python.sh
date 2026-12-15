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

pip_plat_args=()
darwin_expected_tag=''
if [[ $(uname -s) == Darwin ]]; then
    deploy_target=${MACOSX_DEPLOYMENT_TARGET:-13.0}
    export MACOSX_DEPLOYMENT_TARGET="$deploy_target"
    deploy_tag=${deploy_target//./_}
    darwin_expected_tag="macosx_${deploy_tag}_$(uname -m)"
    pip_plat_args=(--config-settings="--build-option=--plat-name=${darwin_expected_tag}")
fi

for provider in off usda; do
    package="$work/staging/openfood-$provider"
    lib="$target/release/${prefix}openfood_${provider}_native.$suffix"
    cp -R "packages/python/openfood-$provider" "$package"
    mkdir -p "$package/openfood_$provider/_native"
    cp "$lib" "$package/openfood_$provider/_native/"
    "$build_python" -m pip wheel --no-index --no-deps --no-build-isolation \
        "${pip_plat_args[@]}" \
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

if [[ -n $darwin_expected_tag ]]; then
    for whl in "$output/"*.whl; do
        base=$(basename -- "$whl")
        if [[ $base == *universal2* || $base != *"-${darwin_expected_tag}.whl" ]]; then
            printf 'Unexpected macOS wheel platform tag in %s (expected %s)\n' "$base" "$darwin_expected_tag" >&2
            exit 1
        fi
    done
fi
