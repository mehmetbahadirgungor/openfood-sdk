#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/package/remap-rustflags.sh
web=false
if [[ ${1:-} == '--web' ]]; then
    web=true
    shift
fi
if [[ $# != 1 ]]; then
    printf 'Usage: %s [--web] <new-output-directory>\n' "$0" >&2
    exit 2
fi

mkdir -- "$1"
output=$(cd -- "$1" && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

case "$(uname -s)" in
    Linux)
        case "$(uname -m)" in
            x86_64|amd64) host_abi=linux_x64 ;;
            aarch64|arm64) host_abi=linux_arm64 ;;
            *) printf '%s\n' 'Unsupported Linux architecture.' >&2; exit 1 ;;
        esac
        prefix=lib; suffix=so
        ;;
    Darwin)
        case "$(uname -m)" in
            x86_64|amd64) host_abi=macos_x64 ;;
            aarch64|arm64) host_abi=macos_arm64 ;;
            *) printf '%s\n' 'Unsupported macOS architecture.' >&2; exit 1 ;;
        esac
        prefix=lib; suffix=dylib
        ;;
    MINGW*|MSYS*|CYGWIN*)
        host_abi=windows_x64; prefix=; suffix=dll
        ;;
    *) printf '%s\n' 'Unsupported Dart packaging host.' >&2; exit 1 ;;
esac

cargo build --locked --release -p openfood-dart-bridge -p openfood-off-native -p openfood-usda-native
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)

if [[ $web == true ]]; then
    bindgen=${WASM_BINDGEN:-wasm-bindgen}
    if [[ $("$bindgen" --version) != 'wasm-bindgen 0.2.130' ]]; then
        printf '%s\n' 'Dart Web requires wasm-bindgen 0.2.130.' >&2
        exit 1
    fi
    cargo build --locked --release --target wasm32-unknown-unknown \
        -p openfood-dart-bridge -p openfood-off-web -p openfood-usda-web
fi

pack() {
    local name=$1 stem=$2 web_stem=$3 stage="$work/staging/$1"
    mkdir -p "$stage/lib/src/native"
    cp -R "packages/dart/$name/lib/." "$stage/lib/"
    cp "packages/dart/$name/README.md" "packages/dart/$name/pubspec.yaml" \
        "packages/dart/$name/LICENSE" "packages/dart/$name/CHANGELOG.md" \
        LICENSE-APACHE LICENSE-MIT THIRD_PARTY_NOTICES.txt "$stage/"
    if [[ -n ${OPENFOOD_DART_NATIVES_DIR:-} && -d "$OPENFOOD_DART_NATIVES_DIR/$name" ]]; then
        cp -R "$OPENFOOD_DART_NATIVES_DIR/$name/." "$stage/lib/src/native/"
    fi
    if [[ -f "$target/release/$prefix$stem.$suffix" ]]; then
        mkdir -p "$stage/lib/src/native/$host_abi"
        cp "$target/release/$prefix$stem.$suffix" "$stage/lib/src/native/$host_abi/"
    fi
    if [[ $web == true ]]; then
        mkdir -p "$stage/web"
        "$bindgen" --target web --no-typescript --out-dir "$stage/web" \
            "$target/wasm32-unknown-unknown/release/$web_stem.wasm"
        cp "packages/dart/$name/web/"*.mjs "$stage/web/"
    fi
    tar -czf "$output/$name-0.1.0.tar.gz" -C "$stage" .
}

pack openfood openfood_dart_bridge openfood_dart_bridge
pack openfood_off openfood_off_native openfood_off_web
pack openfood_usda openfood_usda_native openfood_usda_web
