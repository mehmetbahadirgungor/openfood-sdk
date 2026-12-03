# OpenFood SDK v0.1.0 implementation status

Branch `implementation/mvp`, based on `cf3e356`. Scope is M01–M12 of the
[approved roadmap](docs/implementation-roadmap.md).

| Milestone | Implementation | Validation |
|---|---|---|
| M01 Project Foundation | Workspace and initial development infrastructure complete | Linux local checks passed. Hosted smoke run pending a platform-specific need. |
| M02 Common Data Model | Next | Shared fixtures, coverage and browser build pending |
| M03 Core Engine | Pending M02 | Pending |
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

## Next eligible work

M02-T01, source identity, quantities and common nutrient semantics. M02-T02
adds food, projection, query/result types and shared serialization fixtures.
Applicable requirements include FR-007–012 and NFR-001–013. M04 will validate
the complete nutrient registry and scientific mappings against source datasets.

## Hosted validation and recovery

This run has consumed zero hosted CI minutes and has made no live provider
requests. Current hosted allowances must be rechecked immediately before any
dispatch. Resume by inspecting Git status and history and reading `AGENTS.md`
and this ledger.
