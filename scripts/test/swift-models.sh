#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
source=packages/swift/openfood
swiftc=${SWIFTC:-swiftc}
"$swiftc" -swift-version 6 -warnings-as-errors -parse-as-library \
    -emit-module -emit-module-path "$work/OpenFood.swiftmodule" -module-name OpenFood \
    -emit-library -static -o "$work/libOpenFood.a" \
    "$source/Sources/OpenFood/"{Food,Nutrition,Query,Error,Result}.swift

"$swiftc" -swift-version 6 -warnings-as-errors -parse-as-library \
    -I "$work" -L "$work" -lOpenFood "$source/Tests/model_consumer.swift" -o "$work/swift-models"
"$work/swift-models" tests/fixtures/common/food.json
if "$work/swift-models" --probe-negative-nutrient >/dev/null 2>&1; then
    printf '%s\n' 'Swift NutrientAmount accepted negative value' >&2
    exit 1
fi
if "$work/swift-models" --probe-negative-serving >/dev/null 2>&1; then
    printf '%s\n' 'Swift Serving accepted nonpositive amount' >&2
    exit 1
fi
