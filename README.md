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

## Other SDKs

| Ecosystem | Local package and API guide |
|---|---|
| Dart and Flutter | [OpenFood for Dart](packages/dart/openfood/README.md) |
| Python | [OpenFood for Python](packages/python/openfood/README.md) |
| JavaScript and TypeScript | [OpenFood for JavaScript](packages/javascript/openfood/README.md) |
| Swift | [OpenFood for Swift](packages/swift/openfood/README.md) |
| Kotlin and Java | [OpenFood for the JVM](packages/jvm/README.md) |
| C# | [OpenFood for .NET](packages/dotnet/OpenFood/README.md) |

See [CONTRIBUTING.md](CONTRIBUTING.md), [SECURITY.md](SECURITY.md), and the
[development changelog](CHANGELOG.md). Follow current checks in the
[release validation report](docs/release-validation.md).

## Licensing

The SDK is dual-licensed under [MIT](LICENSE-MIT) or [Apache-2.0](LICENSE-APACHE).
Provider data has separate terms. See [security and license compliance](docs/security-license-compliance.md).
