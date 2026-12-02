# OpenFood SDK — Repository & Module Structure

Status: Approved, 2026-11-27. System Design & Technical Specification, phase 3. This document defines the planned production repository structure, not an implemented directory tree.

## 3.1 Repository Organization

Use a monorepo for the shared Rust core, independent provider crates, language bindings, and idiomatic SDK packages. A monorepo does not imply a single distribution package: core and provider packages remain separately installable and publishable.

```text
openfood-sdk/
├── crates/
│   ├── openfood/
│   ├── openfood-core/
│   ├── openfood-types/
│   ├── openfood-provider/
│   ├── openfood-ffi/
│   └── providers/
│       ├── openfood-off/
│       └── openfood-usda/
├── bindings/
│   ├── dart/
│   ├── python/
│   ├── swift/
│   ├── kotlin/
│   ├── node/
│   ├── wasm/
│   └── dotnet/
├── packages/
│   ├── dart/
│   │   ├── openfood/
│   │   ├── openfood_off/
│   │   └── openfood_usda/
│   ├── python/
│   │   ├── openfood/
│   │   ├── openfood-off/
│   │   └── openfood-usda/
│   ├── javascript/
│   ├── swift/
│   ├── kotlin/
│   └── dotnet/
├── tests/
│   ├── integration/
│   ├── compatibility/
│   ├── fixtures/
│   └── benchmarks/
├── scripts/
│   ├── build/
│   ├── codegen/
│   ├── test/
│   └── release/
├── examples/
│   ├── rust/
│   ├── dart/
│   ├── python/
│   ├── javascript/
│   ├── swift/
│   ├── kotlin/
│   └── dotnet/
├── docs/
├── experiments/
├── .github/
│   └── workflows/
├── codemagic.yaml
├── Cargo.toml
├── Cargo.lock
├── README.md
└── License files (MIT OR Apache-2.0)
```

Existing PoC and benchmark experiments remain separate from production packages. The repository remains private until the approved public-release criteria are satisfied.

## 3.2 Rust Workspace & Crate Structure

| Crate | Responsibility |
|---|---|
| `openfood` | Public Rust SDK facade and entry point. |
| `openfood-core` | Shared search, provider orchestration, caching, aggregation, ranking and resilience. |
| `openfood-types` | Common data models, including food, nutrients, queries and results. |
| `openfood-provider` | Provider interfaces and capability contracts. |
| `openfood-ffi` | Versioned C-compatible ABI for native library interoperability. |
| `openfood-off` | Open Food Facts provider. |
| `openfood-usda` | USDA FoodData Central provider. |

Dependency direction (arrows mean depends on; transitive relationships are not repeated):

```text
openfood ───────────────┐
language bindings ──────┼──> openfood-core
openfood-ffi ───────────┘           │
                                    v
openfood-off ────────────> openfood-provider
openfood-usda ───────────>          │
                                    v
                              openfood-types
```

Bindings may use the appropriate facade or ABI boundary for their validated integration mechanism. Shared types may be consumed directly where needed. This graph expresses architectural direction, not a complete Cargo manifest or an exact public API.

- Core must not depend on concrete providers; providers must not depend on one another.
- Use a root Cargo workspace manifest and workspace lockfile for production Rust members, Edition 2024 and resolver 3.
- Centralize common dependency versions; isolate platform-specific dependencies. Native and browser paths must preserve the platform boundaries approved in the technology stack.
- Provider crates remain independently buildable and publishable.
- Avoid unnecessary crate fragmentation initially: HTTP, cache and ranking are core modules. Their interfaces and internal design are deferred to phase 4.
- Existing experimental harnesses can retain their separate build environments.

## 3.3 Provider Module Organization

Each concrete provider is a separate crate under `crates/providers/` and implements the common provider contract. Both initial providers follow this template where relevant:

```text
openfood-off/ (or openfood-usda/)
├── Cargo.toml
├── src/
│   ├── lib.rs
│   ├── provider.rs
│   ├── client.rs
│   ├── config.rs
│   ├── models.rs
│   └── mapper.rs
└── tests/
```

| Module | Responsibility |
|---|---|
| lib.rs | Crate entry point and public API. |
| provider.rs | Common provider contract implementation. |
| client.rs | Provider-specific API requests. |
| config.rs | Provider configuration and credentials. |
| models.rs | Raw upstream data models. |
| mapper.rs | Conversion to the common OpenFood data model. |
| tests/ | Provider-specific integration tests. |

The template is not a requirement to create unused files. Shared HTTP, retry and cache mechanisms must not be duplicated by providers. The core remains unaware of specific providers. Third-party developers can develop providers without changing the main repository. Detailed provider contracts and implementation design are deferred to phase 6.

## 3.4 Language Binding & SDK Package Organization

Separate the inter-language bridge (`bindings/`) from the idiomatic consumer-facing packages (`packages/`). Rust's consumer packages already reside in `crates/`. Every ecosystem preserves the independently distributable core and provider package distinction. The Dart and Python directories above show examples; exact layouts and names for the remaining registries will follow their conventions and approved package naming decisions.

| Ecosystem | Binding direction | Distribution |
|---|---|---|
| Rust | Direct Rust API | crates.io crates |
| Dart/Flutter | Flutter Rust Bridge | pub.dev packages |
| Python | PyO3 | PyPI wheels |
| JavaScript/TypeScript | NAPI-RS (Node), wasm-bindgen (direct browser) | npm packages |
| Swift | UniFFI | SwiftPM packages and XCFrameworks |
| Kotlin/Java | UniFFI | Maven Central JAR/AAR |
| C# | C ABI / P/Invoke | NuGet packages |

Flutter browser integration uses the FRB browser path verified in the PoC. The binding directory handles data conversion, asynchronous calls and callbacks, error propagation and safe memory/lifecycle management. Common business logic stays in Rust. Generated code and handwritten code are kept separate.

- Provide idiomatic APIs in each host language.
- Non-Rust SDK consumers must not need Cargo, rustc or a Rust toolchain for normal installation and use on supported targets. Publish precompiled native or WASM artifacts as appropriate. Rust consumers use their ordinary Rust/Cargo development environment.
- Core and provider packages remain separately installable and distributable.
- Providers register with and share a compatible SDK instance; do not exchange unstable Rust ABI objects across independently compiled native libraries.
- Preserve the validated binding choices and the shared-core architectural decision, without claiming that every proposed target has passed release validation.

Final build configuration, binary compatibility/versioning and supported platform matrix remain for phase 8. See [Binding & Packaging PoC](binding-packaging-poc.md) and [Testing & Distribution](testing-distribution.md) for the verified results and outstanding pre-release obligations, including production release-candidate validation. The native Intel macOS Dart PoC check has passed; see the binding PoC report.

## 3.5 Test, Build & Documentation Structure

| Location | Purpose |
|---|---|
| Individual crates and SDK packages | Unit tests and package-specific tests. |
| tests/integration/ | Cross-component integration tests. |
| tests/compatibility/ | Cross-language behavior parity and compatibility tests. |
| tests/fixtures/ | Shared test data and upstream API response fixtures. |
| tests/benchmarks/ | Performance and resource-consumption benchmarks. |
| scripts/build/ | Build automation. |
| scripts/codegen/ | Binding generation automation. |
| scripts/test/ | Test automation. |
| scripts/release/ | Release and distribution automation. |
| examples/ | Usage examples for all seven ecosystems. |
| docs/ | Technical and user documentation. |
| experiments/ | PoC and experimental work, excluded from production packages. |

Use shared fixtures to verify consistent behavior across languages. GitHub Actions is the primary CI/CD platform; Codemagic is a complementary/fallback option. While private, use local-first testing and on-demand manual CI; enable automatic workflows after public release readiness. See [phase 8](testing-ci-cd-design.md) and [phase 9](implementation-roadmap.md) for approved CI policy. The exact supported platform matrix remains an implementation deliverable.

## Completion

All five phase 3 decisions are approved. No production code, workspace skeleton or CI workflow is created by this document. The next design phase is 4. Core Architecture Design.

Related approved documents: [Technology Stack](technology-stack.md), [Multi-language SDK Architecture](multi-language-sdk-architecture.md), [Binding & Packaging PoC](binding-packaging-poc.md), [Testing & Distribution](testing-distribution.md).
