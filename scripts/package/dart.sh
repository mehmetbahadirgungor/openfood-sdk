#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/package/remap-rustflags.sh
source scripts/package/native-platform.sh
source scripts/package/new-output-directory.sh
web=false
if [[ ${1:-} == '--web' ]]; then
    web=true
    shift
fi
if [[ $# != 1 ]]; then
    printf 'Usage: %s [--web] <new-output-directory>\n' "$0" >&2
    exit 2
fi

openfood_new_output_directory "$1"
output=$(cd -- "$1" && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

openfood_native_platform
if [[ $native_os == osx ]]; then
    # Dart and Flutter rewrite the install name when they bundle a library.
    openfood_append_rustflags -C link-arg=-Wl,-headerpad_max_install_names
fi

cargo build --locked --release -p openfood-dart-bridge -p openfood-off-native -p openfood-usda-native
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)

if [[ $web == true ]]; then
    bindgen=${WASM_BINDGEN:-wasm-bindgen}
    if [[ $("$bindgen" --version | tr -d '\r') != 'wasm-bindgen 0.2.130' ]]; then
        printf '%s\n' 'Dart Web requires wasm-bindgen 0.2.130.' >&2
        exit 1
    fi
    cargo build --locked --release --target wasm32-unknown-unknown \
        -p openfood-dart-bridge -p openfood-off-web -p openfood-usda-web
fi

pack() {
    local name=$1 stem=$2 web_stem=$3 version stage="$work/staging/$1"
    version=$(sed -n 's/^version: //p' "packages/dart/$name/pubspec.yaml")
    mkdir -p "$stage/lib/src/native"
    cp -R "packages/dart/$name/lib/." "$stage/lib/"
    cp -R "packages/dart/$name/example" "$stage/example"
    cp -R "packages/dart/$name/hook" "$stage/hook"
    cp "packages/dart/$name/README.md" "packages/dart/$name/pubspec.yaml" \
        "packages/dart/$name/LICENSE" "packages/dart/$name/CHANGELOG.md" \
        LICENSE-APACHE LICENSE-MIT THIRD_PARTY_NOTICES.txt "$stage/"
    if [[ -n ${OPENFOOD_DART_NATIVES_DIR:-} && -d "$OPENFOOD_DART_NATIVES_DIR/$name" ]]; then
        cp -R "$OPENFOOD_DART_NATIVES_DIR/$name/." "$stage/lib/src/native/"
    fi
    mkdir -p "$stage/lib/src/native/$dart_abi"
    cp "$target/release/$lib_prefix$stem.$lib_suffix" "$stage/lib/src/native/$dart_abi/"
    if [[ $web == true ]]; then
        mkdir -p "$stage/web"
        "$bindgen" --target web --no-typescript --out-dir "$stage/web" \
            "$target/wasm32-unknown-unknown/release/$web_stem.wasm"
        cp "packages/dart/$name/web/"*.mjs "$stage/web/"
    fi
    "${PYTHON:-python3}" scripts/package/create-tar-gz.py "$stage" . "$output/$name-$version.tar.gz"
}

pack openfood openfood_dart_bridge openfood_dart_bridge
pack openfood_off openfood_off_native openfood_off_web
pack openfood_usda openfood_usda_native openfood_usda_web
