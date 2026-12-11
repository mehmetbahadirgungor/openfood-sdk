#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/package/remap-rustflags.sh
source scripts/test/m12-tools.sh
root=$PWD
m12_require_commands cargo node npm python3 "${CHROMIUM_BIN:-chromium}" "${FIREFOX_BIN:-firefox}"
tsc=$(command -v -- "${TSC:-tsc}")
bindgen=${WASM_BINDGEN:-wasm-bindgen}
if [[ $("$tsc" --version) != 'Version 5.9.3' || $("$bindgen" --version) != 'wasm-bindgen 0.2.130' ]]; then
    printf '%s\n' 'The browser check uses TypeScript 5.9.3 and wasm-bindgen 0.2.130.' >&2
    exit 1
fi

case "$(uname -s)" in
    Linux) prefix=lib; suffix=so ;;
    Darwin) prefix=lib; suffix=dylib ;;
    MINGW*|MSYS*|CYGWIN*) prefix=; suffix=dll ;;
    *) printf '%s\n' 'Unsupported JavaScript test host.' >&2; exit 1 ;;
esac
platform=$(node -p '`${process.platform}-${process.arch}`')
cargo build --locked --release -p openfood-javascript -p openfood-off-native -p openfood-usda-native
cargo build --locked --release --target wasm32-unknown-unknown -p openfood-javascript -p openfood-off-web -p openfood-usda-web
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
site="$work/consumer"
mkdir -p "$site" "$work/bin"
archives=()
for name in openfood openfood-off openfood-usda; do
    package="$work/staging/$name"
    mkdir -p "$package/native/$platform" "$package/wasm"
    cp "packages/javascript/$name/"{package.json,node.mjs,node.d.mts,browser.mjs,browser.d.mts,README.md} "$package/"
    if [[ $name == openfood-off ]]; then
        cp "packages/javascript/$name/options.d.mts" "$package/"
    fi
    cp LICENSE-MIT LICENSE-APACHE THIRD_PARTY_NOTICES.txt "$package/"
    case "$name" in
        openfood)
            wasm=openfood_javascript
            cp "$target/release/${prefix}${wasm}.$suffix" "$package/native/$platform/openfood.node"
            "$tsc" --project packages/javascript/openfood/tsconfig.json --outDir "$package/dist"
            ;;
        *)
            provider=${name#openfood-}
            wasm="openfood_${provider}_web"
            cp "$target/release/${prefix}openfood_${provider}_native.$suffix" "$package/native/$platform/"
            ;;
    esac
    "$bindgen" --target web --no-typescript --out-dir "$package/wasm" \
        "$target/wasm32-unknown-unknown/release/$wasm.wasm"
    archive=$(npm pack --offline --ignore-scripts --pack-destination "$work" "$package")
    tar -tf "$work/$archive" > "$work/files"
    for file in "wasm/${wasm}_bg.wasm" browser.d.mts browser.mjs LICENSE-MIT LICENSE-APACHE THIRD_PARTY_NOTICES.txt; do
        grep -Fxq "package/$file" "$work/files"
    done
    archives+=("$work/$archive")
done

fixture=packages/javascript/openfood/tests
cp "$fixture/browser.html" "$site/index.html"
cp "$fixture/"{browser-smoke.mjs,browser-types.mts} "$site/"
cp "$fixture/"{installed.test.mjs,installed-providers.mjs} "$site/"
cp tests/fixtures/off/product.json tests/fixtures/usda/foundation-detail.json "$site/"
ln -s "$(command -v node)" "$work/bin/node"
ln -s "$(command -v npm)" "$work/bin/npm"
(
    cd "$site"
    export PATH="$work/bin"
    if command -v cargo >/dev/null || command -v rustc >/dev/null || command -v rustup >/dev/null; then
        printf '%s\n' 'Rust tooling must be absent from the npm consumer PATH.' >&2
        exit 1
    fi
    npm install --offline --ignore-scripts --no-fund --no-audit "${archives[@]}"
    "$tsc" --strict --exactOptionalPropertyTypes --module NodeNext --target ES2022 --noEmit browser-types.mts
    "$tsc" --strict --exactOptionalPropertyTypes --module ESNext --moduleResolution Bundler \
        --customConditions browser --target ES2022 --noEmit browser-types.mts
    node --expose-gc --test installed.test.mjs
    node installed-providers.mjs both
)

runner="$root/tests/integration/dart-packages/browser.py"
expected='PASS OpenFood JavaScript browser SDK'
python3 "$runner" "$site" "${CHROMIUM_BIN:-chromium}" "$expected" chromium
python3 "$runner" "$site" "${FIREFOX_BIN:-firefox}" "$expected" firefox

if [[ -n ${OPENFOOD_VERIFIED_ARCHIVES:-} ]]; then
    mkdir -p -- "$OPENFOOD_VERIFIED_ARCHIVES"
    cp -- "${archives[@]}" "$OPENFOOD_VERIFIED_ARCHIVES/"
fi
