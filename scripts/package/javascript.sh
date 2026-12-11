#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/package/remap-rustflags.sh
source scripts/package/new-output-directory.sh
web=true
if [[ ${1:-} == '--web' ]]; then
    shift
fi
if [[ $# != 1 ]]; then
    printf 'Usage: %s [--web] <new-output-directory>\n' "$0" >&2
    exit 2
fi

tsc=$(command -v -- "${TSC:-tsc}")
if [[ $("$tsc" --version | tr -d '\r') != 'Version 5.9.3' ]]; then
    printf '%s\n' 'The JavaScript packager uses TypeScript 5.9.3.' >&2
    exit 1
fi
bindgen=${WASM_BINDGEN:-}
if [[ -z $bindgen ]]; then
    if command -v wasm-bindgen >/dev/null 2>&1; then
        bindgen=$(command -v wasm-bindgen)
    elif [[ -x $PWD/target/openfood-tools/wasm-bindgen-0.2.130/bin/wasm-bindgen ]]; then
        bindgen=$PWD/target/openfood-tools/wasm-bindgen-0.2.130/bin/wasm-bindgen
    else
        bindgen=wasm-bindgen
    fi
fi
if [[ $("$bindgen" --version | tr -d '\r') != 'wasm-bindgen 0.2.130' ]]; then
    printf '%s\n' 'Browser WASM packaging requires wasm-bindgen 0.2.130.' >&2
    exit 1
fi
openfood_new_output_directory "$1"
output=$(cd -- "$1" && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

case "$(uname -s)" in
    Linux) prefix=lib; suffix=so ;;
    Darwin) prefix=lib; suffix=dylib ;;
    MINGW*|MSYS*|CYGWIN*) prefix=; suffix=dll ;;
    *) printf '%s\n' 'Unsupported JavaScript packaging host.' >&2; exit 1 ;;
esac
platform=$(node -e 'process.stdout.write(`${process.platform}-${process.arch}`)')

cargo build --locked --release -p openfood-javascript -p openfood-off-native -p openfood-usda-native
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
cargo build --locked --release --target wasm32-unknown-unknown \
    -p openfood-javascript -p openfood-off-web -p openfood-usda-web

for name in openfood openfood-off openfood-usda; do
    stage="$work/staging/$name"
    mkdir -p "$stage/native/$platform"
    cp "packages/javascript/$name/"{package.json,node.mjs,node.d.mts,README.md} "$stage/"
    if [[ -f "packages/javascript/$name/options.d.mts" ]]; then
        cp "packages/javascript/$name/options.d.mts" "$stage/"
    fi
    cp LICENSE-MIT LICENSE-APACHE THIRD_PARTY_NOTICES.txt "$stage/"
    if [[ -n ${OPENFOOD_JS_NATIVES_DIR:-} && -d "$OPENFOOD_JS_NATIVES_DIR/$name" ]]; then
        cp -R "$OPENFOOD_JS_NATIVES_DIR/$name/." "$stage/native/"
    fi
    case "$name" in
        openfood)
            wasm=openfood_javascript
            cp "$target/release/${prefix}${wasm}.$suffix" "$stage/native/$platform/openfood.node"
            "$tsc" --project packages/javascript/openfood/tsconfig.json --outDir "$stage/dist"
            ;;
        *)
            provider=${name#openfood-}
            wasm="openfood_${provider}_web"
            cp "$target/release/${prefix}openfood_${provider}_native.$suffix" "$stage/native/$platform/"
            ;;
    esac
    if [[ $web == true ]]; then
        mkdir -p "$stage/wasm"
        cp "packages/javascript/$name/"{browser.mjs,browser.d.mts} "$stage/"
        "$bindgen" --target web --no-typescript --out-dir "$stage/wasm" \
            "$target/wasm32-unknown-unknown/release/$wasm.wasm"
    fi
    archive=$(npm pack --offline --ignore-scripts --pack-destination "$output" "$stage")
    archive=${archive%$'\r'}
    tar -tf "$output/$archive" > "$work/files"
    for required in node.mjs node.d.mts browser.mjs browser.d.mts "wasm/${wasm}_bg.wasm" LICENSE-MIT LICENSE-APACHE THIRD_PARTY_NOTICES.txt; do
        grep -Fxq "package/$required" "$work/files"
    done
done
