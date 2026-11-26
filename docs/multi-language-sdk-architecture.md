# OpenFood SDK — Multi-language SDK Architecture

Status: Approved architectural direction, 2026-11-24. Individual binding technologies, supported platforms and release packaging remain subject to technical validation.

## 6.0 Approved decision record — 2026-11-26

**Decision:** Architecture A — Shared Rust Core across all seven language ecosystems.

The seven ecosystems are Rust, Dart/Flutter, Python, Swift, Kotlin/Java, JavaScript/TypeScript, and C#. Shared SDK behavior is implemented once in Rust. Each ecosystem provides an idiomatic host API and uses its native package format to distribute the Rust-backed SDK.

This decision is final for the current PoC. The open POC-007 gates validate platform execution and package consumption; they do not reopen the architecture choice. Physical-device checks remain part of pre-release validation. The mobile throughput discrepancy remains part of production performance optimization.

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
Before selecting or promising support for a binding, validate:

| Capability | Priority |
|---|---|
| Asynchronous calls | Required |
| Foreign-language custom provider callbacks | High |
| Independently installable provider packages | High |
| Safe memory and lifecycle management | Required |
| Straightforward installation and distribution | Required |

Investigate how separately distributed provider packages safely register with and share a compatible Rust core instance. Do not assume native binaries or Rust trait objects can be exchanged safely across independently compiled libraries. Validate async custom providers first with a Dart–Rust proof of concept, then validate additional language/platform combinations separately. Cross-language ranking callbacks are also a target under FR-015.

Candidate binding tools discussed (not selected): Flutter Rust Bridge for Dart; UniFFI for Swift/Kotlin; PyO3 or UniFFI for Python; NAPI-RS for Node.js; wasm-bindgen for browser WebAssembly; C-compatible FFI for additional languages. Exact mechanisms, supported feature sets and distribution strategy are deferred to prototypes and technical design.
