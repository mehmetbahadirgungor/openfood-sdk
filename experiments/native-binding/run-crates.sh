#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/source/core" "$work/installed/core" "$work/consumer/src"
cp "$root/../uniffi-binding/"{Cargo.toml,Cargo.lock} "$work/source/core/"
cp -r "$root/../uniffi-binding/src" "$work/source/core/"
for provider in off usda; do
  mkdir -p "$work/source/$provider/src" "$work/installed/$provider"
  cat >"$work/source/$provider/Cargo.toml" <<TOML
[package]
name = "openfood-poc-$provider"
version = "0.1.0"
edition = "2024"
[dependencies]
openfood-poc-uniffi = { version = "=0.1.0", path = "../core", default-features = false }
async-trait = "=0.1.89"
TOML
  cat >"$work/source/$provider/src/lib.rs" <<RUST
use openfood_poc_uniffi::{Provider, SearchError};

pub struct FixtureProvider;

#[async_trait::async_trait]
impl Provider for FixtureProvider {
    async fn search(&self, query: String) -> Result<String, SearchError> {
        Ok(format!("$provider:{query}"))
    }
}
RUST
done
for package in core off usda; do
  tar -czf "$work/$package.tar.gz" -C "$work/source/$package" .
  tar -xzf "$work/$package.tar.gz" -C "$work/installed/$package"
done
cat >"$work/consumer/Cargo.toml" <<'TOML'
[package]
name = "openfood-crate-consumer"
version = "0.1.0"
edition = "2024"
[dependencies]
openfood-poc-uniffi = { version = "=0.1.0", path = "../installed/core", default-features = false }
openfood-poc-off = { version = "=0.1.0", path = "../installed/off" }
openfood-poc-usda = { version = "=0.1.0", path = "../installed/usda" }
tokio = { version = "=1.48.0", features = ["macros", "rt"] }
TOML
cat >"$work/consumer/src/main.rs" <<'RUST'
use std::sync::Arc;
use openfood_poc_uniffi::{Client, SearchError};

#[tokio::main(flavor = "current_thread")]
async fn main() {
    let client = Client::new();
    assert!(client.register("off".into(), Arc::new(openfood_poc_off::FixtureProvider)));
    assert!(client.register("usda".into(), Arc::new(openfood_poc_usda::FixtureProvider)));
    let (off, usda) = tokio::join!(
        client.search("off".into(), "apple".into()),
        client.search("usda".into(), "süt".into()),
    );
    assert_eq!(off.unwrap(), "off:apple");
    assert_eq!(usda.unwrap(), "usda:süt");
    assert!(client.remove("off".into()));
    assert!(matches!(
        client.search("off".into(), "".into()).await,
        Err(SearchError::UnknownProvider),
    ));
    println!("PASS independent Cargo provider archives share one Rust client");
}
RUST
if [[ -n "${POC_CRATE_TARGET:-}" ]]; then
  : "${POC_CRATE_BINARY:?set POC_CRATE_BINARY to the destination executable path}"
  cargo build --manifest-path "$work/consumer/Cargo.toml" --target "$POC_CRATE_TARGET"
  cp "$work/consumer/target/$POC_CRATE_TARGET/debug/openfood-crate-consumer" "$POC_CRATE_BINARY"
else
  cargo run --manifest-path "$work/consumer/Cargo.toml"
fi
