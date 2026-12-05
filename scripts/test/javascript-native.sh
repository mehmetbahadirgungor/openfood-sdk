#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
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
