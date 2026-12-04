# OpenFood SDK

OpenFood is a provider-independent food data SDK. The approved v0.1.0 scope
covers the shared Rust implementation and seven consumer ecosystems. See the
[implementation roadmap](docs/implementation-roadmap.md) for release criteria
and the [implementation ledger](IMPLEMENTATION_STATUS.md) for current progress.

## Local development

Install Rust through rustup and run `bash scripts/test/rust.sh` from a checkout.
Rustup selects the toolchain and components in `rust-toolchain.toml`. Production
workspace commands exclude the experiments, which have their own environments.
The Production Rust GitHub Actions workflow uses the same script and supports
manual dispatch.

## Rust SDK

See the [Rust API guide](crates/openfood/README.md) and run the standalone
offline consumer with `cargo run --manifest-path examples/rust/Cargo.toml`.
The [Open Food Facts](crates/providers/openfood-off/README.md) and
[USDA FoodData Central](crates/providers/openfood-usda/README.md) adapters
can be installed independently.

## Licensing

The SDK is dual-licensed under [MIT](LICENSE-MIT) or [Apache-2.0](LICENSE-APACHE).
Provider data has separate terms. See [security and license compliance](docs/security-license-compliance.md).
