# Contributing to OpenFood SDK

Thank you for your interest in contributing to OpenFood SDK!

## Architecture & Scope

- **Keep shared business logic in Rust:** Common models, normalization,
  caching, resilience policies, ranking, deduplication, and provider adapters
  live under `crates/`. Language bindings (`bindings/`) and host SDKs
  (`packages/`) should stay thin and idiomatic.
- **Preserve provider independence:** The core SDK must never depend on concrete
  providers (`openfood-off`, `openfood-usda`), and providers must never depend
  on each other. Non-Rust consumers must not require a Rust toolchain on
  supported targets.
- **Preserve data fidelity & provenance:** Never fabricate nutrition values,
  conflate missing with zero, or silently overwrite conflicting source values.
- See the [approved roadmap](docs/implementation-roadmap.md),
  [MVP scope](docs/mvp-scope.md), and
  [requirements traceability matrix](docs/requirements-traceability-matrix.md)
  for design context.

## Local Setup & Verification

1. Install the pinned Rust toolchain via [rustup](https://rustup.rs/)
   (`rust-toolchain.toml` selects the required version and components).
2. Run the Rust formatting, lint, test, and build checks:
   ```bash
   bash scripts/test/rust.sh
   ```
3. Run the relevant SDK or packaging test scripts under `scripts/test/` for any
   affected language binding or package (e.g., `rust-packages.sh`,
   `dart-native.sh`, `python.sh`, `javascript-native.sh`, `swift-packages.sh`,
   `jvm-packages.sh`, `dotnet-packages.sh`, `compatibility.sh`).
4. Use deterministic offline fixtures under `tests/fixtures/` for unit and
   integration tests. Never commit credentials, `.env` files, or real API keys.
5. Verify dependency licenses and notices whenever `Cargo.lock` changes:
   ```bash
   python3 scripts/package/third-party-notices.py --check
   ```

## Pull Requests & CI

- Keep changes focused, include regression tests for bug fixes and new behavior,
  and update relevant documentation.
- CI workflows operate with least-privilege `contents: read` permissions and
  never expose release credentials to pull requests.
- Maintainers and automated release validation workflows track release readiness
  in [IMPLEMENTATION_STATUS.md](IMPLEMENTATION_STATUS.md) and
  [Beta Release Manifest](docs/m12-beta-release-manifest.md).

## Licensing & Security

- Contributions are dual-licensed under [MIT](LICENSE-MIT) or
  [Apache-2.0](LICENSE-APACHE) (`MIT OR Apache-2.0`), matching the project
  license. Preserve applicable third-party license and attribution notices.
- Report suspected security vulnerabilities privately via
  [SECURITY.md](SECURITY.md) rather than opening a public issue.
