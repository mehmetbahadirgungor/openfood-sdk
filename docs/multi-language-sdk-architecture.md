# OpenFood SDK — Multi-language SDK Architecture

Status: Approved architectural direction, 2026-11-24. Binding paths were subsequently selected and validated at PoC level; final supported targets and production release packaging remain implementation deliverables.

## 6.0 Approved decision record — 2026-11-26

**Decision:** Architecture A — Shared Rust Core across all seven language ecosystems.

The seven ecosystems are Rust, Dart/Flutter, Python, Swift, Kotlin/Java, JavaScript/TypeScript, and C#. Shared SDK behavior is implemented once in Rust. Each ecosystem provides an idiomatic host API and uses its native package format to distribute the Rust-backed SDK.

This decision is final for the current PoC. POC-007 is complete with documented release validation exceptions. Physical-device checks remain part of pre-release validation. The mobile throughput discrepancy remains part of production performance optimization.

## 6.1 Shared Rust Core
Implement shared business logic once in Rust, including the common data model, normalization, provider orchestration, aggregation, ranking, caching and resilience. Language-specific SDKs use this core through bindings rather than reimplementing business logic independently.

## 6.2 Idiomatic SDKs
Expose separately distributable SDKs that follow each consuming language's conventions. Consumers should not need Rust or FFI expertise for normal SDK usage. The target ecosystem includes Rust, Dart/Flutter, Python, Swift, Kotlin/Java, JavaScript/TypeScript and C#; support is phased and not a claim of existing implementations.

Illustrative usage, not final API signatures:
- Rust: `let foods = client.search("apple").await?;`
- Dart: `final foods = await client.search("apple");`
- Python: `foods = await client.search("apple")`

Use each ecosystem's native distribution conventions. Selective provider installation follows section 5.2; the mechanism need not be identical across ecosystems.

## 6.3 Feature Parity
Aim for consistent models, normalization rules, query behavior, error semantics and extensibility across SDKs. Clearly document platform-specific limitations and feature availability. Language-specific API ergonomics may differ without changing shared behavior.

## 6.4 Binding Validation
The following criteria guided binding selection and remain production acceptance requirements:

| Capability | Priority |
|---|---|
| Asynchronous calls | Required |
| Foreign-language custom provider callbacks | High |
| Independently installable provider packages | High |
| Safe memory and lifecycle management | Required |
| Straightforward installation and distribution | Required |

The [completed binding PoC](binding-packaging-poc.md) demonstrates separate provider packages sharing a core and async host-language callbacks with lifecycle/error handling on the recorded targets. No repeat architecture PoC is required. Preserve the validated contract boundaries; do not exchange unstable Rust ABI objects across separately compiled libraries. Production integration and package validation are normal milestone acceptance work. Cross-language ranking callbacks remain an implementation validation item under FR-015.

Approved binding paths (see [Public API Design §7.9](public-api-design.md#79-language-specific-api-design)): native Rust; Flutter Rust Bridge for Dart/Flutter; PyO3 for Python; NAPI-RS for Node.js and wasm-bindgen for direct browser JavaScript/TypeScript; UniFFI for Swift and Kotlin/Java (with language adapters as needed); C ABI/P/Invoke for C#. Final platform matrix, package layouts and production compatibility checks remain implementation deliverables.
