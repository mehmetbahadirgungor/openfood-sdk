#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
checkout="$work/checkout with spaces"
mkdir -p "$checkout/src" "$checkout/target/openfood-tools/python-packaging/bin" "$work/bin"
ln -s "$root/scripts" "$checkout/scripts"
cat > "$checkout/Cargo.toml" <<'TOML'
[package]
name = "openfood-remap-fixture"
version = "0.0.0"
edition = "2024"

[workspace]

[lints.rust]
unexpected_cfgs = { level = "deny", check-cfg = ['cfg(openfood_fixture)'] }
TOML
cat > "$checkout/src/main.rs" <<'RUST'
#[cfg(not(openfood_fixture))]
compile_error!("Caller-provided Rust flags are required");

fn main() {}
RUST
(
    cd -- "$checkout"
    unset CARGO_ENCODED_RUSTFLAGS CARGO_LLVM_COV
    export RUSTFLAGS='--cfg openfood_fixture'
    source scripts/package/remap-rustflags.sh
    cargo check --offline --quiet
)
(
    cd -- "$checkout"
    unset CARGO_LLVM_COV
    export CARGO_ENCODED_RUSTFLAGS=$'--cfg\x1fopenfood_fixture'
    source scripts/package/remap-rustflags.sh
    cargo check --offline --quiet
)

if [[ $(uname -s) == Linux && $(uname -m) == x86_64 ]]; then
    # The fallback exists, but the actual benchmark must forward the caller's override.
    touch "$checkout/target/openfood-tools/python-packaging/bin/python"
    chmod +x "$checkout/target/openfood-tools/python-packaging/bin/python"
    cat > "$work/bin/cargo" <<'SH'
#!/bin/bash
[[ $1 == build && $PYO3_PYTHON == "$PYTHON" && -d $CARGO_TARGET_DIR && ${CARGO_ENCODED_RUSTFLAGS:-} == *'=/openfood-sdk'* ]] || exit 1
exit 73
SH
    chmod +x "$work/bin/cargo"
    status=0
    unset CARGO_ENCODED_RUSTFLAGS CARGO_LLVM_COV
    PATH="$work/bin:$PATH" PYTHON="$work/explicit-python" CARGO_TARGET_DIR="$work/new-target" \
        bash "$checkout/scripts/test/release-benchmarks.sh" || status=$?
    [[ $status == 73 ]]
fi

printf '%s\n' 'Release remapping and benchmark tool selection passed.'
