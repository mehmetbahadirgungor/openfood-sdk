#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
seconds=${OPENFOOD_FUZZ_SECONDS:-15}
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/corpus"
artifacts="$PWD/target/release-fuzz-artifacts"
mkdir -p "$artifacts"
cp -- tests/fixtures/common/food.json tests/fixtures/off/*.json tests/fixtures/usda/*.json "$work/corpus/"
cargo +nightly fetch --locked --manifest-path tests/fuzz/Cargo.toml
for target in common_model off_parser usda_parser wire_codec; do
    cargo +nightly fuzz run --fuzz-dir tests/fuzz --target-dir "$PWD/target/release-fuzz" \
        "$target" "$work/corpus" -- -max_total_time="$seconds" -max_len=65536 -artifact_prefix="$artifacts/"
done
