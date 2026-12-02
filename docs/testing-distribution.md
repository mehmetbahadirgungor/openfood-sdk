# OpenFood SDK — Testing & Distribution

Status: Approved, 2026-11-24. Exact coverage targets, platform matrix and toolchain versions are deferred to system design.

## 9.1 Testing Strategy

| Test category | Objective |
|---|---|
| Unit testing | Verify core algorithms, models, normalization and policies. |
| Integration testing | Verify providers and core work together. |
| Contract testing | Verify official and custom providers implement the shared contract. |
| Binding testing | Verify Rust-to-language and language-to-Rust communication, async operations, errors and object lifecycle. |
| Cross-language testing | Verify consistent behavior across all seven target SDK ecosystems. |
| Performance testing | Measure SDK overhead, CPU, RAM and package size separately from upstream network latency. |
| Security testing | Verify credential isolation, input validation and safe memory/FFI behavior. |
| End-to-end testing | Verify SDK behavior in standalone consumer examples, including a Flutter example app. |

Most tests should use mock providers and permitted fixtures, without calling external APIs. Run live upstream tests separately, respecting credentials, API limits and provider terms. Exact test coverage and benchmark targets will be determined during technical design and prototyping.

## 9.2 CI/CD

Use GitHub Actions as the primary CI platform and Codemagic as a fallback, within a USD 0 paid budget. During private development, use local-first validation and manual CI only when needed; no automatic push/PR-update or scheduled development runs. The following automatic trigger matrix applies once public, with mandatory full release validation regardless of visibility. See [phase 8](testing-ci-cd-design.md) and [phase 9](implementation-roadmap.md).

| Trigger | Checks or actions |
|---|---|
| Push / pull request | Tests, lint, formatting and build checks. |
| Scheduled | Dependency security checks and live provider API checks. |
| Release | Build and validate distributable packages. |
| Approved release | Publish packages to the respective registries. |

Keep secrets out of source control and logs. Protect publication credentials and require an approved release before publishing. The exact workflows, runner matrix and registry authentication mechanisms remain technical design decisions.

Reference: https://docs.github.com/en/actions/using-jobs/using-a-matrix-for-your-jobs

## 9.3 Distribution & Versioning

- Use Semantic Versioning (MAJOR.MINOR.PATCH).
- Target the first public release at 0.1.0.
- Distribute via each language ecosystem's package manager: crates.io, pub.dev, PyPI, npm, Swift Package Manager, Maven Central and NuGet.
- Maintain compatibility between core and independently installable provider packages; validate compatibility across native bindings.
- Generate changelogs and release notes automatically.
- Aim for straightforward installation without requiring consumers to install Rust when using non-Rust SDKs.
- Document supported platforms and limitations. Finalize concrete package layouts and build artifacts after binding validation.

## 9.4 Public Release Checklist

The following checks must be completed before making the repository public and releasing the MVP:

- [ ] All approved MVP features are implemented.
- [ ] All seven target language ecosystems are validated.
- [ ] Automated tests pass.
- [ ] Performance benchmark results are published.
- [ ] API documentation, installation instructions and usage examples are available.
- [ ] LICENSE-MIT and LICENSE-APACHE are included.
- [ ] README.md, CONTRIBUTING.md and SECURITY.md are available.
- [ ] Provider licenses and usage terms are reviewed.
- [ ] Repository history is reviewed for secrets and security issues.
- [ ] Standalone Flutter example-app integration is validated.
- [ ] Package installation and distribution are tested.
- [ ] Install and execute release candidates on a physical iOS device and a physical Android ARM64 device. The Redmi result covers the standalone Rust fixture. Release candidates still require both checks.
- [x] PoC: hosted Dart macOS x64 packages validated on native Intel macOS on December 1, 2026 (separate from Rosetta). See [binding PoC evidence](binding-packaging-poc.md). Production release-candidate validation remains required.
- [ ] Verify the final platform and package support matrix, additional release browser versions, and real-provider deployment.

The repository remains private until MVP completion and release readiness checks. No automatic visibility change is authorized by this document.
