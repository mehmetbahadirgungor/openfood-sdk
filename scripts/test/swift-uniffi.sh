#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
swiftc=${SWIFTC:-swiftc}
case "$(uname -s)" in
    Linux) suffix=so; install_name=() ;;
    Darwin) suffix=dylib; install_name=(-Xlinker -install_name -Xlinker @rpath/libOpenFoodBridge.dylib) ;;
    *) printf '%s\n' 'The Swift bridge check requires Linux or macOS.' >&2; exit 1 ;;
esac

cargo build --locked --release -p openfood-uniffi -p openfood-off-native -p openfood-usda-native
cargo build --locked -p openfood-uniffi --features bindgen --bin openfood-bindgen
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
release="$target/release"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
generated="$work/generated"
mkdir -p "$generated"
"$target/debug/openfood-bindgen" generate "$release/libopenfood_uniffi.$suffix" \
    --language swift --out-dir "$generated" --no-format

modulemap="$generated/OpenFoodBridgeFFI.modulemap"
"$swiftc" -swift-version 6 -parse-as-library -emit-library -emit-module \
    -module-name OpenFoodBridge -emit-module-path "$generated/OpenFoodBridge.swiftmodule" \
    -I "$generated" -Xcc "-fmodule-map-file=$modulemap" \
    -L "$release" -lopenfood_uniffi -Xlinker -rpath -Xlinker "$release" \
    "${install_name[@]}" "$generated/OpenFoodBridge.swift" -o "$generated/libOpenFoodBridge.$suffix"
"$swiftc" -swift-version 6 -parse-as-library \
    -I "$generated" -Xcc "-fmodule-map-file=$modulemap" \
    -L "$generated" -lOpenFoodBridge -Xlinker -rpath -Xlinker "$generated" \
    bindings/uniffi/tests/swift_consumer.swift -o "$work/swift-consumer"

source=packages/swift/openfood
"$swiftc" -swift-version 6 -warnings-as-errors -parse-as-library \
    -emit-module -module-name OpenFood -emit-module-path "$generated/OpenFood.swiftmodule" \
    -I "$generated" -Xcc "-fmodule-map-file=$modulemap" \
    -emit-library -static "$source"/Sources/OpenFood/*.swift -o "$generated/libOpenFood.a"
"$swiftc" -swift-version 6 -warnings-as-errors -parse-as-library \
    -I "$generated" -Xcc "-fmodule-map-file=$modulemap" \
    -L "$generated" -lOpenFood -lOpenFoodBridge -Xlinker -rpath -Xlinker "$generated" \
    "$source/Tests/client_consumer.swift" -o "$work/swift-client"

(
    export PATH="$work"
    if command -v cargo >/dev/null || command -v rustc >/dev/null || command -v rustup >/dev/null; then
        printf '%s\n' 'Rust tooling must be absent from the Swift consumer PATH.' >&2
        exit 1
    fi
    OPENFOOD_OFF_LIBRARY="$release/libopenfood_off_native.$suffix" \
    OPENFOOD_USDA_LIBRARY="$release/libopenfood_usda_native.$suffix" \
        "$work/swift-consumer"
    OPENFOOD_FIXTURE_PATH="$PWD/tests/fixtures/common/food.json" "$work/swift-client"
)
