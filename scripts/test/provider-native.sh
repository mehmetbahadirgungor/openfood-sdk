#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
off_dependencies=$(cargo tree --locked -p openfood-off-native --edges normal --prefix none)
usda_dependencies=$(cargo tree --locked -p openfood-usda-native --edges normal --prefix none)
if [[ "$off_dependencies" == *'openfood-usda '* || "$usda_dependencies" == *'openfood-off '* ||
      "$off_dependencies" == *'openfood-core '* || "$usda_dependencies" == *'openfood-core '* ]]; then
    printf '%s\n' 'Provider libraries must install independently and use the host core.' >&2
    exit 1
fi
cargo build --locked -p openfood-off-native -p openfood-usda-native
case "$(uname -s)" in
  Linux) prefix=lib; suffix=so ;;
  Darwin) prefix=lib; suffix=dylib ;;
  MINGW*|MSYS*|CYGWIN*) prefix=; suffix=dll ;;
  *) printf '%s\n' 'Unsupported native provider test host.' >&2; exit 1 ;;
esac
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
OPENFOOD_OFF_LIBRARY="$target/debug/${prefix}openfood_off_native.$suffix" \
OPENFOOD_USDA_LIBRARY="$target/debug/${prefix}openfood_usda_native.$suffix" \
    cargo test --locked -p openfood-provider-native --test libraries -- --ignored
