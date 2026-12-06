# Contributing to OpenFood

Use the [approved roadmap](docs/implementation-roadmap.md), [MVP scope](docs/mvp-scope.md),
and [requirements traceability matrix](docs/requirements-traceability-matrix.md)
to identify the task and its acceptance criteria. Follow [AGENTS.md](AGENTS.md)
for this repository's development and verification process.

1. Install the pinned Rust toolchain through rustup and run `bash scripts/test/rust.sh`.
2. Run the checks for the affected SDK and provider packages under `scripts/test`.
3. Use deterministic fixtures under `tests/fixtures` when verifying behavior.
4. Document the test results and any unresolved validation in [IMPLEMENTATION_STATUS.md](IMPLEMENTATION_STATUS.md).

Keep shared behavior in Rust and preserve provenance and source restrictions.
The core and both official providers have independent packages. Normal SDK
installation should only need the consumer's language toolchain.

Contributions are available under [MIT](LICENSE-MIT) or [Apache-2.0](LICENSE-APACHE).
Preserve applicable third-party license and attribution notices.

Private development uses local verification and on-demand CI. Release
validation and maintainer approval follow the [Testing and CI/CD design](docs/testing-ci-cd-design.md).
Use the [security reporting process](SECURITY.md) for sensitive findings.
