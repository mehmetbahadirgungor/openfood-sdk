# OpenFood SDK — Implementation Roadmap

Status: Approved — System Design & Technical Specification, phase 9. This roadmap consolidates the five approved implementation planning decisions. It does not claim implementation completion or authorize publication, visibility changes, or CI execution. The [MVP scope](mvp-scope.md), [functional requirements](functional-requirements.md), [non-functional requirements](non-functional-requirements.md), and approved technical designs remain authoritative.

## 9.1 Implementation Sequence

1. Project foundation: Cargo workspace, crate structure and minimal on-demand CI infrastructure.
2. Common Data Model: Food, Nutrient, Unit, Query and Result types.
3. Provider contract: provider interface, capabilities and configuration.
4. Core engine: routing, HTTP/platform abstraction, lifecycle, error handling and resilience.
5. Open Food Facts provider.
6. USDA FoodData Central provider.
7. Core features: cache, ranking, deduplication and localization.
8. Rust public SDK and integration tests.
9. Dart/Flutter SDK: bindings, packaging and standalone consumer-app integration.
10. Python SDK (PyO3).
11. JavaScript/TypeScript SDK (NAPI-RS and wasm-bindgen).
12. Swift SDK (UniFFI).
13. Kotlin/Java SDK (UniFFI).
14. C# SDK (C ABI/P/Invoke).
15. Release validation: complete supported test matrix, documentation and distribution.

Use the approved [repository structure](repository-module-structure.md) and [binding architecture](multi-language-sdk-architecture.md). Review PoC evidence and reusable fixtures, but do not treat prototype code as production-ready. Validate binding contracts early rather than waiting for the entire Rust core. Add tests with each feature; keep common business logic in Rust. Dart is the first non-Rust SDK to validate real usage through a standalone Flutter example app. The order of subsequent bindings may be adjusted to actual technical dependencies; all seven ecosystems remain mandatory for MVP.

### Private development: local-first testing, on-demand CI/CD

- Run routine builds, formatting, lint, tests and relevant quality checks locally.
- Do not automatically run CI on every commit, push, or PR update; disable scheduled/nightly development jobs while private.
- Use GitHub Actions manually for significant milestone validation or targets/checks that cannot be reliably validated locally. Codemagic remains a fallback only when necessary. Prefer minimal Linux jobs initially; expand the matrix as needed.
- Preserve mandatory quality and security checks: local evidence is acceptable where sufficient; use on-demand CI for required checks that need it. Never skip a required check to save quota. Defer completion/release if validation cannot be performed within free resources.
- Before release, execute the full supported validation matrix. Once public, enable the approved automatic CI policy in [phase 8](testing-ci-cd-design.md).
- Paid CI/CD budget: USD 0. Keep the repository private until MVP readiness and explicit maintainer approval for a visibility change.

## 9.2 Milestones & Deliverables

| ID | Milestone | Acceptance / deliverable |
|---|---|---|
| M01 | Project Foundation | Workspace and basic development infrastructure ready. |
| M02 | Common Data Model | Shared data model and serialization tests pass. |
| M03 | Core Engine | Provider contract, routing, HTTP and lifecycle work. |
| M04 | Official Providers | OFF and USDA integrations work. |
| M05 | Rust SDK | All MVP Rust functionality implemented and validated. |
| M06 | Dart SDK | Flutter binding, packaging and standalone Flutter example-app integration validated. |
| M07 | Python SDK | PyPI-compatible package validated. |
| M08 | JavaScript SDK | Node.js and direct browser/WASM validated. |
| M09 | Swift SDK | SwiftPM and native integration validated. |
| M10 | Kotlin / Java SDK | JVM and Android integration validated. |
| M11 | C# SDK | .NET and NuGet packages validated. |
| M12.1 | Public Beta Readiness | Pre-publication security/privacy audit, licensing/notices/dependency verification, public docs & support matrix, `0.1.0-beta.1` release manifest & ecosystem versioning plan, public-repo CI hardening, and independent readiness review. |
| M13.1 | Public Beta Release (`0.1.0-beta.1`) | Explicit maintainer approval, pre-visibility hygiene, public repository launch, GitHub Prerelease `v0.1.0-beta.1` (and optional rebuilt prerelease packages if separately authorized), and beta smoke checks. |
| M12.2 | Full Release Readiness | All full-release M12 criteria satisfied on free public GitHub runners + Cloudflare Free staging: full 39/39 multi-arch artifact matrix, `x86_64` & `arm64` iOS simulators, Android API 24 & 36 emulators, 4-browser live public HTTPS staging (incl. physical iPhone 15 Pro Safari), Policy #2–#6 sign-offs, 41/41 multi-CPython wheels, final combined 6-ABI assembly & 6/6 Rust-free consumer reruns, near-release audit refresh, and independent final review (physical Android ARM64 & physical iOS native Release explicitly deferred to `v0.1.x` per 2026-12-18 maintainer approval). |
| M13.2 | Full `0.1.0` Release | Final `0.1.0` published across all seven registries in dependency order and post-release smoke tests completed. |

Track work with GitHub Issues and Milestones rather than requiring an additional project management service. Each milestone has an objective, tasks, deliverables, acceptance criteria and dependencies. Do not impose arbitrary dates before measuring actual implementation velocity.

### Definition of Done

- Implementation is complete and applicable FR/NFR requirements are satisfied.
- Required tests, formatting and lint checks pass; use local evidence where sufficient.
- Relevant documentation is updated and acceptance criteria verified.
- Changes are committed and pushed to GitHub. In an authorized autonomous run, verified commits are pushed by fast-forward to the designated private implementation branch; main is not merged without maintainer approval. Run CI only when required under the private-development policy.

## 9.3 Task Breakdown & Dependencies

Hierarchy: Roadmap → Milestone → Task (GitHub Issue) → Subtasks (implementation, tests, documentation). Use manageable, independently verifiable tasks, e.g. M02-T01. Use native issue dependencies/sub-issues where appropriate.

Task template: Task ID; objective; applicable FR/NFR IDs; dependencies; implementation scope; acceptance criteria; test requirements. Use the [Requirements Traceability Matrix](requirements-traceability-matrix.md) to identify planned coverage. Refine task and test identifiers during milestone planning, and attach actual validation evidence before closing a requirement.

Main milestone dependency order: M01 → M02 → M03 → M04 → M05 → M06. M07–M11 can proceed independently after M06 where technical dependencies permit. Under the maintainer-approved staged public release strategy, M12 and M13 are split into **M12.1 (Public Beta Readiness) → M13.1 (Public Beta Release `0.1.0-beta.1`) → M12.2 (Full Release Readiness) → M13.2 (Full `0.1.0` Release)**. Every original M12 acceptance criterion is preserved; incomplete platform-specific validation gates are deferred to M12.2 rather than removed or weakened. Early binding feasibility checks remain allowed. Exact task-level dependencies will be defined when planning each milestone.

Progressive planning: detail a milestone's tasks before starting it; do not create every future issue now. Do not begin work with unresolved mandatory dependencies. Include tests and documentation within each task; avoid unnecessary tracking overhead. Development loop: plan → implement → local validation → review → CI validation if necessary → commit/push → complete. During a maintainer-authorized autonomous run, routine tasks proceed without per-task approval under [agent instructions](../AGENTS.md). Maintain a persistent implementation ledger and track pending validation separately; continue independent eligible work when a gate is blocked, without bypassing mandatory dependencies. All M12 readiness criteria and the explicit maintainer approval gate remain mandatory. No task or milestone is considered implemented by this document.

## 9.4 Risk Management

| ID | Risk | Initial priority | Mitigation / response |
|---|---|---|---|
| R01 | Provider API changes | High | Independent adapters, contract tests; update affected adapter. |
| R02 | API rate limits | High | Provider-aware rate limiting and permitted caching. |
| R03 | Data licensing incompatibility | High | Preserve provenance and license information; review terms before release. |
| R04 | Incorrect nutrient normalization | High | Mapping and semantic correctness tests. |
| R05 | FFI memory safety | High | Ownership, lifecycle and memory safety tests. |
| R06 | Platform incompatibility | High | Early target validation; investigate unsupported combinations explicitly. |
| R07 | Binding library sustainability | Medium | Pin versions; evaluate alternatives if needed. |
| R08 | High CPU or memory consumption | Medium | Benchmarks, baselines and regression checks. |
| R09 | CI quota exhaustion | Medium | Local-first testing, manual CI and free alternative runners; defer if necessary. |
| R10 | Seven-ecosystem workload | High | Shared Rust logic, incremental independent milestones. |
| R11 | Security vulnerabilities | High | Dependency audits and security tests; block on unresolved critical/high-risk issues. |
| R12 | Project abandonment | High | Independently useful milestones and scope control. |

Multi-language maintenance, external provider dependency and source-data licensing are particularly important. SDK code licensing does not override provider data licenses (including OFF ODbL and applicable attribution/usage obligations).

Reassess risks at milestone start; use targeted PoCs for critical uncertainty. Revisit architecture decisions if necessary and obtain approval before expanding MVP scope or changing approved decisions. Avoid mandatory paid services and do not compromise required tests or quality criteria. Risk priorities are qualitative initial assessments and may be refined with implementation evidence.

## 9.5 MVP Completion & Release Criteria

### Functional and ecosystem completion

All applicable MVP FRs/NFRs must be satisfied; OFF and USDA providers, host-language custom providers, common functionality and independently installable core/provider packages must work. Post-MVP features are not release blockers. Rust/crates.io, Dart/pub.dev, Python/PyPI, JavaScript/npm, Swift/SwiftPM, Kotlin/Java/Maven Central and C#/NuGet must all be validated for the MVP. Non-Rust consumers must not need a Rust toolchain on supported targets. Maintain semantic parity.

### Release readiness checklists (M12.1 Public Beta & M12.2 Full `0.1.0`)

Under the maintainer-approved staged release strategy, release readiness is separated into two sequential gates. **No original M12 requirement is removed or weakened** — every incomplete platform-specific, hardware, or live-staging gate is explicitly preserved under M12.2.

#### M12.1 — Public Beta Readiness checklist (`0.1.0-beta.1` — COMPLETED & PUBLISHED IN M13.1)

- [x] Comprehensive pre-publication security and privacy audit covering full Git history, branches, tags, workflows, historical CI logs, artifacts, documentation, secrets, credentials, and sensitive metadata completed and reported for maintainer sign-off.
- [x] Licensing (`MIT OR Apache-2.0`), `THIRD_PARTY_NOTICES.txt` (including Python mirrors), `cargo audit`, `cargo deny`, provider data terms (OFF ODbL / USDA CC0), coverage baselines, and known production defects verified.
- [x] Public repository documentation ready: `README.md`, `SECURITY.md`, `CONTRIBUTING.md`, `CHANGELOG.md`, installation instructions, and transparent platform-support matrix.
- [x] Beta release manifest (`docs/m12-beta-release-manifest.md`) prepared with ONLY verified durable artifacts, accurately documented limitations, and consistent 7-ecosystem beta versioning (`0.1.0-beta.1` / PEP 440 `0.1.0b1`) without misrepresenting existing `0.1.0` candidate `889102a` archives.
- [x] GitHub Actions hardened for public repository operation and untrusted contributions (`permissions: contents: read`, SHA-pinned actions, `persist-credentials: false`, pinned/checksummed tools, no `pull_request_target`, no fork-accessible secrets).
- [x] All existing validation evidence durably preserved outside `target/` and all deferred full-release gates tracked under M12.2 with a post-public free standard GitHub-hosted runner plan.
- [x] Independent M12.1 readiness review completed and explicit maintainer approval obtained before visibility change and `v0.1.0-beta.1` GitHub Prerelease publication (`M13.1`).

#### M12.2 — Full Release Readiness checklist (`0.1.0`, reconciled with 2026-12-18 maintainer release-policy approval)

- [x] All approved MVP features and required tests pass; coverage targets (`94.25%` Rust core/provider/wire lines, `91.00%` `provider-native/host.rs`) and full supported platform/language matrix validated across all **39/39** multi-architecture slices (`108/108` staged files) on candidate `b75a98ca` (source-equivalent to immutable pre-rewrite `889102a`).
- [x] Production benchmark results across all supported platforms verified and preserved; blocking security issues resolved and near-release security audit refreshed (`cargo audit` 0 vulnerabilities, `cargo deny` PASS, `gitleaks` 0 leaks).
- [x] Standalone Flutter example-app integration validated (widget tests, Android ARM64 release APK build + API 24 `5/5` / API 36 `4/4` emulators, `arm64` & `x86_64` iOS Simulators). *Per 2026-12-18 maintainer release-policy approval, physical Android ARM64 and physical iOS native Release execution are explicitly deferred to `v0.1.x` and documented as `v0.1.0` limitations (never claimed physically verified).*
- [x] Minimum-runtime and platform-support policy decisions (Policy Items #2–#6, **41/41** multi-CPython `cp310–cp314` ABI wheel matrix, macOS `macosx_13_0_<arch>` wheel alignment) finalized with explicit 2026-12-18 maintainer sign-off and reflected with tested-versus-declared separation in `README.md`, `CHANGELOG.md`, and `docs/m12-platform-validation.md`.
- [x] Provider data licenses and current usage terms reviewed (OFF ODbL / USDA CC0, `THIRD_PARTY_NOTICES.txt` verified across all packaged archives).
- [x] All seven ecosystem final combined multi-architecture packages assembled and validated (`m12-combined-verify.yml` run `49614867645`, `13/13` PASS, `72/72` embedded binaries), including clean installs, **6/6** truly Rust-free non-Rust consumers, absent-provider single-provider checks, and core/provider compatibility.
- [x] Public HTTPS live browser staging verified across Chromium `159`, Firefox `162`, genuine macOS Safari `27.2` (run `50238477453`), and physical iPhone 15 Pro Safari on Cloudflare Free plan (real OFF & proxied USDA, `COOP`/`COEP`/`CORP`/`CSP`/`CORS`, second-origin HTTP `403`, rate limit `429`), with temporary staging resources deleted and verified torn down.
- [x] Artifact integrity, SHA-256 checksums, and provenance verified across the complete release bundle (`25` sealed stages, `644` checksummed files); **independent final release-readiness audit** (`Independent Final M12.2 Release-Readiness Auditor`) completed with **PASS (0 blocking defects)**. **M12.2 is CLOSED** — awaiting explicit maintainer M13.2 publication authorization ([M13.2 Publication Plan](m13-2-publication-plan.md)).

Preserve the detailed checklists in [Testing & Distribution](testing-distribution.md) and [Testing & CI/CD Design](testing-ci-cd-design.md). Completed PoC checks are not substitutes for production release validation.

### Staged public releases (M13.1 Public Beta & M13.2 Full `0.1.0`)

Target `v0.1.0-beta.1` (M13.1) followed by `v0.1.0` (M13.2), SemVer 2.0 (PEP 440 `0.1.0b1` for PyPI), `MIT OR Apache-2.0` SDK license, zero paid CI/CD budget, no mandatory central server or telemetry.

- **M13.1 sequence:** complete M12.1 → verify pre-visibility checklist → obtain explicit maintainer approval for visibility change → perform pre-visibility repo hygiene (merge `implementation/mvp` → `main`, prune stale PoC branches, purge/audit private Actions runs, execute Git history decision) → make repository public → publish `v0.1.0-beta.1` GitHub Prerelease (and separately rebuilt `0.1.0-beta.1`/`0.1.0b1` prerelease registry packages only if explicitly authorized) → beta smoke checks → enter M12.2 on free public GitHub runners.
- **M13.2 sequence:** complete M12.2 → verify full 0.1.0 checklist → obtain explicit maintainer approval → publish final `0.1.0` packages across all seven registries in dependency order → post-release smoke tests → complete M13.2.

No automatic visibility change or package publication is authorized. Handle partial publication according to phase 8.8.

## Completion and next step

All five implementation-roadmap design decisions are approved. System Design & Technical Specification (phases 1–9) is complete. The next phase is implementation, starting with M01 — Project Foundation: plan its concrete tasks and acceptance criteria before beginning production code. This document does not create issues, milestones, workflows or production code.
