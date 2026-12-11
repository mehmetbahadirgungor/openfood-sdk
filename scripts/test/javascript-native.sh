#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/test/m12-tools.sh
case "${1:-}" in
    ''|--package|--providers) ;;
    *) printf 'Usage: %s [--package|--providers]\n' "$0" >&2; exit 1 ;;
esac
m12_require_commands cargo node
if [[ -n ${1:-} ]]; then m12_require_commands npm tar "${TSC:-tsc}"; fi
case "$(uname -s)" in
    Linux) prefix=lib; suffix=so ;;
    Darwin) prefix=lib; suffix=dylib ;;
    MINGW*|MSYS*|CYGWIN*) prefix=; suffix=dll ;;
    *) printf '%s\n' 'Unsupported Node.js test host.' >&2; exit 1 ;;
esac

cargo build --locked -p openfood-javascript -p openfood-off-native -p openfood-usda-native
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)/debug
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cp "$target/${prefix}openfood_javascript.$suffix" "$work/openfood.node"
OPENFOOD_NODE_ADDON="$work/openfood.node" \
OPENFOOD_OFF_LIBRARY="$target/${prefix}openfood_off_native.$suffix" \
OPENFOOD_USDA_LIBRARY="$target/${prefix}openfood_usda_native.$suffix" \
    node --test packages/javascript/openfood/tests/native.test.mjs

if [[ -z ${1:-} ]]; then
    exit 0
fi

tsc=$(command -v -- "${TSC:-tsc}")
if [[ $("$tsc" --version) != 'Version 5.9.3' ]]; then
    printf '%s\n' 'The JavaScript package check uses TypeScript 5.9.3.' >&2
    exit 1
fi
platform=$(node -p '`${process.platform}-${process.arch}`')
cargo build --locked --release -p openfood-javascript
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)/release
package="$work/staging/openfood"
consumer="$work/consumer"
mkdir -p "$package/native/$platform" "$consumer" "$work/bin"
cp packages/javascript/openfood/{package.json,node.mjs,node.d.mts,README.md} "$package/"
cp LICENSE-MIT LICENSE-APACHE THIRD_PARTY_NOTICES.txt "$package/"
cp "$target/${prefix}openfood_javascript.$suffix" "$package/native/$platform/openfood.node"
"$tsc" --project packages/javascript/openfood/tsconfig.json --outDir "$package/dist"
archive=$(npm pack --offline --ignore-scripts --pack-destination "$work" "$package")
tar -tf "$work/$archive" > "$work/archive-files"
for file in "native/$platform/openfood.node" dist/client.js dist/models.d.ts node.d.mts LICENSE-MIT LICENSE-APACHE THIRD_PARTY_NOTICES.txt; do
    grep -Fxq "package/$file" "$work/archive-files"
done

cp packages/javascript/openfood/tests/installed.test.mjs "$consumer/"
cp packages/javascript/openfood/tests/installed-types.mts "$consumer/"
cp examples/javascript/pantry.mjs "$consumer/"
ln -s "$(command -v node)" "$work/bin/node"
ln -s "$(command -v npm)" "$work/bin/npm"
(
    cd "$consumer"
    export PATH="$work/bin"
    if command -v cargo >/dev/null || command -v rustc >/dev/null || command -v rustup >/dev/null; then
        printf '%s\n' 'Rust tooling must be absent from the npm consumer PATH.' >&2
        exit 1
    fi
    npm install --offline --ignore-scripts --no-fund --no-audit "$work/$archive"
    "$tsc" --strict --exactOptionalPropertyTypes --module NodeNext --target ES2022 --noEmit installed-types.mts
    coverage=()
    if [[ ${OPENFOOD_NODE_COVERAGE:-0} == 1 ]]; then
        coverage=(--experimental-test-coverage '--test-coverage-include=**/node_modules/openfood/dist/**/*.js')
    fi
    node --expose-gc --test "${coverage[@]}" installed.test.mjs
    pantry=$(node pantry.mjs)
    if [[ $pantry != 'Rolled oats (pantry)' ]]; then
        printf 'Unexpected pantry search output: %s\n' "$pantry" >&2
        exit 1
    fi
)

if [[ ${1:-} != --providers ]]; then
    exit 0
fi

cargo build --locked --release -p openfood-off-native -p openfood-usda-native
for provider in off usda; do
    name="openfood-$provider"
    library="${prefix}openfood_${provider}_native.$suffix"
    package="$work/staging/$name"
    fixture="$work/$provider"
    mkdir -p "$package/native/$platform" "$fixture"
    cp "packages/javascript/$name/"{package.json,node.mjs,node.d.mts,README.md} "$package/"
    if [[ $provider == off ]]; then
        cp "packages/javascript/$name/options.d.mts" "$package/"
    fi
    cp LICENSE-MIT LICENSE-APACHE THIRD_PARTY_NOTICES.txt "$package/"
    cp "$target/$library" "$package/native/$platform/"
    provider_archive=$(npm pack --offline --ignore-scripts --pack-destination "$work" "$package")
    tar -tf "$work/$provider_archive" > "$work/provider-files"
    for file in "native/$platform/$library" node.d.mts LICENSE-MIT LICENSE-APACHE THIRD_PARTY_NOTICES.txt; do
        grep -Fxq "package/$file" "$work/provider-files"
    done
    "$work/bin/node" --input-type=module - "$package/package.json" "$name" <<'JS'
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const metadata = JSON.parse(readFileSync(process.argv[2]));
assert.equal(metadata.name, process.argv[3]);
assert.equal(metadata.license, 'MIT OR Apache-2.0');
assert.deepEqual(metadata.peerDependencies, { openfood: '>=0.1.0 <0.2.0' });
assert.equal(metadata.dependencies, undefined);
JS
    cp packages/javascript/openfood/tests/installed-providers.mjs "$fixture/"
    (
        cd "$fixture"
        export PATH="$work/bin"
        npm install --offline --ignore-scripts --no-fund --no-audit "$work/$archive" "$work/$provider_archive"
        node installed-providers.mjs "$provider"
    )
    if [[ $provider == off ]]; then
        off_archive=$provider_archive
    fi
done

cp packages/javascript/openfood/tests/installed-provider-types.mts "$work/usda/"
(
    cd "$work/usda"
    export PATH="$work/bin"
    npm install --offline --ignore-scripts --no-fund --no-audit "$work/$off_archive"
    npm ls --all
    "$tsc" --strict --exactOptionalPropertyTypes --module NodeNext --target ES2022 --noEmit installed-provider-types.mts
    node installed-providers.mjs both
)

# Check successful fixture responses using the exact installed provider libraries.
OPENFOOD_OFF_LIBRARY="$work/usda/node_modules/openfood-off/native/$platform/${prefix}openfood_off_native.$suffix" \
OPENFOOD_USDA_LIBRARY="$work/usda/node_modules/openfood-usda/native/$platform/${prefix}openfood_usda_native.$suffix" \
    cargo test --locked -p openfood-provider-native --test libraries -- --ignored
