#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
dart=$(command -v -- "${DART:-dart}")
if [[ $dart == */* && $dart != /* ]]; then
    dart="$PWD/$dart"
fi
cargo build --locked -p openfood-dart-bridge
case "$(uname -s)" in
  Linux) library=libopenfood_dart_bridge.so ;;
  Darwin) library=libopenfood_dart_bridge.dylib ;;
  MINGW*|MSYS*|CYGWIN*) library=openfood_dart_bridge.dll ;;
  *) printf '%s\n' 'Unsupported native test host.' >&2; exit 1 ;;
esac
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
cd packages/dart/openfood
"$dart" pub get --offline
"$dart" analyze
OPENFOOD_DART_LIBRARY="$target/debug/$library" "$dart" test
