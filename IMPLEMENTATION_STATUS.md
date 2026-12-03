# OpenFood SDK v0.1.0 implementation status

Branch `implementation/mvp`, based on `cf3e356`. Scope is M01–M12 of the
[approved roadmap](docs/implementation-roadmap.md).

| Milestone | Implementation | Validation |
|---|---|---|
| M01 Project Foundation | Workspace and initial development infrastructure complete | Linux local checks passed. Hosted smoke run pending a platform-specific need. |
| M02 Common Data Model | Shared Rust model and typed requests/results complete | Linux tests, coverage, audit and WASM compile passed. Provider mapping and language parity remain open. |
| M03 Core Engine | Provider contract, client registry, routing and HTTPS I/O implemented. Cache and resilience integration active. | Native suite and WASM compile/lint passed. Browser runtime and full policies pending. |
| M04 Official Providers | Pending M03 | Pending |
| M05 Rust SDK | Pending M04 | Pending |
| M06 Dart and Flutter | Pending M05 | Pending |
| M07 Python | Pending M06 | Pending |
| M08 JavaScript and TypeScript | Pending M06 | Pending |
| M09 Swift | Pending M06 | Pending |
| M10 Kotlin and Java | Pending M06 | Pending |
| M11 C# | Pending M06 | Pending |
| M12 Release Readiness | Pending M01–M11 | Full production matrix, physical Android ARM64/iOS and maintainer approval pending |

## M01 checkpoints

- M01-T01, `4a33935` — Preserved the Edition 2024 Cargo workspace and existing
  `openfood-types` member. Experiments remain excluded.
- [M01-T02](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/1),
  `Set up local Rust verification and manual CI` — Added the pinned Rust 1.96.0
  toolchain, a reusable local validation script, a manual-only Linux job,
  developer instructions and the approved dual license texts. No empty crates
  were added. Acceptance covers the foundation portions of NFR-023–028.
  `bash -n scripts/test/rust.sh`, `bash scripts/test/rust.sh`, `actionlint
  .github/workflows/production-rust.yml` (v1.7.7), and `git diff --check` passed
  locally. The starting crate has no executable model code or tests to measure
  for coverage and no external dependencies to audit.

## M02 checkpoint

`Implement the shared food, nutrition and request models` covers
[M02-T01](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/2) and
[M02-T02](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/3).
The acceptance slice covers FR-007–012 and NFR-008–013 for the shared model and
the typed shapes needed for retrieval, partial results and localization.
The contract validates GTINs and serving IDs, uses one dynamic nutrient
collection with typed registry getters, and preserves bases, explicit zero,
qualifiers and provenance. JSON import treats null nutrients as missing and
keeps Float64 precision. Independent review led to regression tests for both
cases and ambiguous serving references. Core search and provider integration
remain separate acceptance gates.

- `bash scripts/test/rust.sh` passed with 29 tests on Linux x86_64.
- `cargo llvm-cov --locked -p openfood-types --summary-only --fail-under-lines 90`
  passed with 99.34% reported line coverage.
- `cargo check --locked -p openfood-types --target wasm32-unknown-unknown` and
  `cargo audit --no-fetch --deny warnings` passed. WASM runtime execution is
  pending browser SDK validation.
- `cargo package --locked -p openfood-types --allow-dirty` built the local
  crate archive. The shared-fixture integration test runs from the repository
  and is excluded from the archive. Registry metadata and release packaging
  remain M12 work.

## M03 checkpoints

- [M03-T01](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/4),
  `Define async provider and HTTPS transport contracts` — Contract portions
  of FR-001–006, FR-018–025, FR-030 and NFR-009–010/NFR-023–028. The new
  provider crate supports dynamic custom providers, thread-safe native
  futures, local browser futures, capability reporting and cancellation.
  Independent review confirmed platform bounds and identified two contract
  fixes. Barcode verification preserves partial matches, and the transport
  contract disables automatic redirects. The workspace suite passed 35 tests,
  including 6 provider tests. `cargo check --locked -p openfood-provider
  --target wasm32-unknown-unknown --all-targets`, `cargo llvm-cov --locked -p
  openfood-provider --summary-only` (98.82% reported line coverage) and
  `cargo audit --no-fetch --deny warnings` passed. The contract defines bounds
  and cancellation expectations. Actual I/O enforcement is M03-T03 work.
- [M03-T02](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/5) and
  the transport portion of [M03-T03](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/6),
  `Implement core routing, lifecycle, and secure HTTPS transports` — Registered
  providers are isolated per client. Bounded asynchronous routing preserves
  provider outcomes, record identity, grouping, per-provider pagination and
  batch ordering. Independent review led to fixes for cancellation isolation,
  queued requests against removed registrations, malformed batch responses and
  invalid source identities. Actual HTTPS I/O now uses Reqwest/Rustls on native
  and streaming Fetch on browser targets. The workspace suite passed 56 tests,
  including 21 core tests and loopback TLS checks. `cargo llvm-cov --locked -p
  openfood-core --summary-only` reported 94.41% line coverage on native code.
  `cargo check` and Clippy passed with `--target wasm32-unknown-unknown --all-targets`.
  `cargo audit --no-fetch --deny warnings` passed with webpki-roots 1.0.12
  after resolving RustSec RUSTSEC-2026-0381. Fetch runtime behavior remains
  unverified. The local browser harness needs the matching wasm-bindgen CLI.

## Next eligible work

[M03-T03](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/6) cache and
resilience integration, request deadlines, rate limiting, circuit state,
localization fallback and sanitized diagnostics. M04 will validate the nutrient
registry and scientific mappings against source datasets.

## Hosted validation and recovery

This run has consumed zero hosted CI minutes and has made no live provider
requests. Current hosted allowances must be rechecked immediately before any
dispatch. Resume by inspecting Git status and history and reading `AGENTS.md`
and this ledger.
