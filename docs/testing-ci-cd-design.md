# OpenFood SDK — Testing & CI/CD Design

Status: Approved — System Design & Technical Specification, phase 8. This document consolidates the eight approved testing and CI/CD design decisions. It supplements [testing and distribution requirements](testing-distribution.md), [binding PoC](binding-packaging-poc.md), and [public API design](public-api-design.md). Design approval is not a claim of implemented tests, workflows, or release readiness.

## 8.1 Testing Strategy

Use unit, integration, provider contract, binding, cross-language, performance, security and end-to-end tests. Verify core algorithms, normalization, deduplication, caching, policies, provider compatibility and lifecycle/error semantics. Most tests must run offline with controlled mocks; live OFF and USDA tests run separately within provider terms, API limits and credential constraints. New functionality and bug fixes require appropriate tests. A standalone Flutter example app serves as the end-to-end consumer integration validation environment.

## 8.2 Test Fixtures & Mocking

- Maintain shared, deterministic fixtures under `tests/fixtures/{off,usda,common}`; use integration and compatibility test suites (e.g. `tests/integration`, `tests/compatibility`).
- Use synthetic or recorded, sanitized, license-compatible provider responses; never commit API keys or sensitive data.
- Share fixtures and expected semantic results across all seven language ecosystems.
- Cover successful responses, HTTP 429 and 503, malformed JSON, missing data, timeouts and provider failures. Test predictable handling without network access or reliance on upstream availability.
- Keep fixtures versioned, repeatable and representative of supported provider contracts.

## 8.3 Code Coverage & Quality Gates

| Component | Minimum coverage target |
|---|---:|
| Rust core and common data model | 90% |
| Provider implementations | 85% |
| FFI and language SDKs | 80% |

Exclude automatically generated binding code and measure each language SDK independently. Use cargo-llvm-cov for Rust. Targets are approved design goals, not measured production coverage. Coverage metric details and language-specific tooling must be validated during implementation. Scenario-based tests remain mandatory for critical behavior.

PRs require passing relevant tests, coverage, formatting, blocking lint checks, builds, security and regression checks. While private, local evidence is sufficient where reliable; run manual CI for required checks that need hosted or independent validation. Use cargo test, cargo llvm-cov, cargo fmt, cargo clippy, cargo audit and cargo build for Rust. Failed required gates block merge; rerun after correction and complete review before merging. Temporary live upstream failures alone must not block merge. Run the full supported matrix before release.

## 8.4 Cross-language & Platform Testing

Validate semantic parity across Rust, Dart/Flutter, Python, JavaScript/TypeScript, Swift, Kotlin/Java and C#. Shared fixtures must produce equivalent normalized results, error codes, units and missing-data semantics. Verify native and browser/WASM paths separately, supported minimum OS and language/toolchain versions, callbacks, async/concurrent operations, ownership, object lifecycle and memory safety. Install non-Rust packages on clean supported systems without a Rust toolchain. Test platform-specific restrictions and preserve physical-device and native-architecture validation requirements. Final supported target matrices and minimum versions are implementation deliverables; PoC results do not replace release-candidate validation.

## 8.5 Performance Benchmarks

Measure initialization, SDK-only processing latency, end-to-end latency, idle/load memory, CPU, throughput, FFI overhead, cache behavior and binary/package size. Exercise single and multiple providers, cache hits/misses/TTL expiry, 1/8/32/128 concurrent requests, large normalization/deduplication workloads, sustained use, and native versus WASM execution.

Use release builds, controlled mock servers, warm-up, repeatable fixtures and comparable environments. Report p50/p95/p99 latency and maintain independent platform/language baselines; publish results. Reuse the existing architecture-comparison benchmark harness where applicable, Criterion.rs for Rust microbenchmarks, and platform profilers.

Initial relative regression policy: less than 5% degradation is normal, 5–10% requires investigation, and greater than 10% blocks merge if confirmed by repeated comparable measurements. A single noisy CI run is insufficient. These are provisional thresholds; establish production baselines and confirm thresholds before enforcing them. Do not invent absolute CPU, memory or latency budgets from PoC measurements.

## 8.6 Security Testing

Cover input/response validation, oversized or malformed data and resource exhaustion, HTTPS/TLS and redirects, credential redaction, FFI safety/lifecycle, dependency risks and privacy. Use cargo audit, cargo deny, cargo fuzz, Miri and secret scanning where applicable.

| Check | PR | Scheduled | Release |
|---|---|---|---|
| Dependency audit | Yes | Yes | Yes |
| Input/response validation | Yes | — | Yes |
| Secret scanning | Yes | — | Yes |
| Fuzz testing | — | Yes | Yes |
| Miri | — | Yes | Yes |
| FFI security | Relevant changes | — | Yes |

Unresolved critical/high-risk security issues block merge and release. Treat upstream responses as untrusted. Use controlled tests; do not require live APIs. Provide private vulnerability reporting through SECURITY.md. No mandatory central security service or telemetry. Basic security testing is required for MVP; expand fuzzing and advanced memory analysis progressively. Exact resource limits and test durations remain implementation deliverables.

## 8.7 CI/CD Pipeline

GitHub Actions is the primary CI/CD platform; Codemagic is a complementary/fallback option. Self-hosted runners may be used if needed within the zero-cost policy. Keep reusable platform-independent test/build logic in repository scripts (e.g. `scripts/`). Use GitHub checks to gate PRs under the public automatic CI policy. During private development, use local validation and on-demand CI as specified below.

The following automated trigger matrix applies after the repository becomes public; during private development, perform relevant checks locally or via on-demand manual CI. Release validation is mandatory regardless of visibility.

| Check | PR | Nightly/scheduled | Release |
|---|---|---|---|
| Formatting, lint, unit/integration tests, coverage | Yes | Yes | Yes |
| Cross-platform/language tests | Affected targets | Full | Full |
| Security audit | Yes | Yes | Yes |
| Fuzz testing | — | Yes | Yes |
| Performance benchmarks | Relevant changes | Yes | Yes |
| Live provider tests | — | Yes | Yes |
| Package publication | — | — | Approved release only |

Change detection must account for dependencies: core changes affect dependent SDKs; provider changes affect related contracts/integrations; FFI changes affect dependent bindings; language changes affect that ecosystem; documentation changes require documentation checks; CI changes require affected workflows. Required checks must report a result even when expensive jobs are skipped. Use dependency/build caching, parallel jobs within limits, cancellation of superseded builds and artifact reuse; avoid duplicate runs across CI services. Retain useful test, coverage, benchmark, security and build reports with bounded storage/retention.

Keep publication credentials and secrets inaccessible to untrusted fork PRs; grant minimal permissions and pin CI dependencies/tool versions. Required failures block merge/release; transient live-provider failures alone do not block PR merge.

### Private development & staged public transition policy (approved in phase 9.1 / M12.1)

Routine development validation runs locally. Disable automatic per-commit, push, PR-update and nightly/scheduled development CI while the repository is private. Use manual GitHub Actions at significant milestone checkpoints or for validation unavailable locally; use Codemagic only if needed. Required quality checks remain mandatory; reliable local evidence is acceptable, otherwise run manual CI or defer completion.

Under the approved staged public release strategy (**M12.1 → M13.1 → M12.2 → M13.2**):
- **During M12.1 (still private):** Workflows remain `workflow_dispatch`-only, hardened for public repository security (`permissions: contents: read`, 40-char SHA-pinned actions, `persist-credentials: false`, pinned/SHA-256-verified tool downloads, `npm install --ignore-scripts`, zero `pull_request_target`, zero fork-accessible secrets).
- **After M13.1 public visibility flip (entering M12.2):** Standard GitHub-hosted runners (`ubuntu-24.04`, `ubuntu-24.04-arm`, `windows-2025`, `windows-11-arm`, `macos-15`, `macos-15-intel`) become free for public repositories within GitHub's standard service limits. Execute the remaining M12.2 native validation batches on free standard public GitHub runners (with Codemagic M2 as fallback), and enable selective `pull_request` CI only with read-only permissions, no `pull_request_target`, no secret exposure to fork PRs, and isolated release caches.
- **Before M13.2 (`0.1.0`):** Every deferred original M12 full-release matrix, hardware, and live-staging gate must pass. See [Implementation Roadmap](implementation-roadmap.md) and [Beta Release Manifest](m12-beta-release-manifest.md).

### Resource budget and quota management

- Monthly paid CI/CD budget: USD 0. Do not use paid runners or allow quota overruns to create charges.
- While private, respect the applicable free allowance and storage limits. Once public, use standard GitHub-hosted runners, whose compute usage is free under GitHub's current policy; job duration, concurrency, cache/artifact storage and other service restrictions still apply. See [GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions) and [runner reference](https://docs.github.com/en/actions/reference/runners/github-hosted-runners).
- Use Codemagic only when needed; proposed initial allocation of a 500-minute free allowance, if available: 350 minutes normal CI, 100 release validation, 50 reserve. Verify actual allowances before use; adjust to measured durations, never assume a fixed vendor entitlement.
- Reduce unnecessary work, use selective PR testing, and adjust scheduled full tests from nightly to weekly if resources require it. Never waive mandatory release tests because of quota limits; use an eligible alternative runner or defer release.
- Exact workflow schedule, runner selection, quotas, retention and budget controls are implementation deliverables. No automatic visibility change is authorized.

## 8.8 Release & Distribution Validation

Preserve the seven approved target ecosystems and distribution channels:

| Ecosystem | Channel |
|---|---|
| Rust | crates.io |
| Dart/Flutter | pub.dev |
| Python | PyPI |
| JavaScript/TypeScript | npm |
| Swift | Swift Package Manager |
| Kotlin/Java | Maven Central |
| C#/.NET | NuGet |
| Native binaries | GitHub Releases where applicable |

Distribution targets do not require all ecosystem packages to publish simultaneously. This does not relax the existing MVP public-release checklist or seven-ecosystem validation requirement.

Before publication, run the full supported test matrix, validate package layout, clean installation, dependency resolution, API/ABI compatibility, compatible core/provider/binding versions, documentation/examples and security. Use dry runs where supported. Validate the actual packaged artifact, including installations without Rust for non-Rust consumers and required real-device tests.

Release sequence: release candidate → full test matrix → build/package → clean installation tests → security/integrity validation → maintainer approval → publish → post-publication smoke tests. Publish the same validated artifact where possible; use SHA-256 checksums for native binaries, provenance where supported, least-privilege publication credentials and trusted publishing/OIDC where available. Exclude secrets and unnecessary files. Handle partial publication safely: retain successful immutable publications, retry only failed steps, use registry-supported deprecation/yanking/withdrawal mechanisms as applicable, and issue a corrective version if necessary.

Keep the zero-cost CI policy and do not skip required tests. Under the approved staged public release strategy, M13.1 (`0.1.0-beta.1` / PEP 440 `0.1.0b1`) publishes only transparently documented beta scope without misrepresenting existing `0.1.0` artifacts, while M12.2 completes every deferred full-release validation gate prior to M13.2 (`0.1.0`). Preserve SemVer and explicit maintainer approval before any visibility change or registry publication.

## Completion and remaining work

All eight phase 8 design decisions are approved. No production code, workflow configuration, package publication, repository visibility change or new test execution is included in this document. Existing PoC evidence remains evidence of prototype feasibility, not full release certification. Phase 9, [Implementation Roadmap](implementation-roadmap.md), is approved; its private-development trigger policy supplements this design.
