#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/corpus"
artifacts="$PWD/target/release-fuzz-artifacts"
mkdir -p "$artifacts"
cp -- tests/fixtures/common/food.json tests/fixtures/off/product.json \
    tests/fixtures/usda/foundation-detail.json "$work/corpus/"
cargo +nightly fetch --locked --manifest-path tests/fuzz/Cargo.toml
cargo +nightly fuzz run --fuzz-dir tests/fuzz --target-dir "$PWD/target/release-fuzz" \
    common_model "$work/corpus" -- -max_total_time=25 -max_len=65536 -artifact_prefix="$artifacts/"
