# OpenFood SDK — MVP Scope

Status: Approved, 2026-11-24. The first public release must cover all seven target language ecosystems. Concrete binding tools and supported platform combinations require technical validation.

## 8.0 Functional Scope

| Capability | MVP status |
|---|---|
| Shared Rust core | Included |
| Common Data Model | Included |
| Open Food Facts provider | Included |
| USDA FoodData Central provider | Included |
| Text search, barcode lookup and provider ID lookup | Included, subject to provider capabilities |
| Multi-provider access and selection | Included |
| Data profiles and field selection | Included |
| Deduplication and configurable ranking | Included |
| Custom providers | Included |
| Caching and error handling | Included |
| Localization | Included |
| Basic logging | Included |
| Custom cache storage (FR-035) | Post-MVP |
| Request coalescing (FR-036) | Post-MVP |
| Advanced custom logging and metrics (FR-044/045) | Post-MVP |

The previously approved functional and non-functional requirements remain the source of truth. Detailed acceptance tests and implementation boundaries will be defined during technical design and testing. Provider capabilities and usage terms must be respected.

## 8.1 MVP Language Support

All seven ecosystems are included in the MVP, not deferred until after the public release.

| Language | Candidate binding technology | Intended distribution |
|---|---|---|
| Rust | Native Rust API | crates.io |
| Dart / Flutter | Flutter Rust Bridge | pub.dev |
| Python | PyO3 | PyPI |
| JavaScript / TypeScript | NAPI-RS / wasm-bindgen | npm |
| Swift | UniFFI | Swift Package Manager |
| Kotlin / Java | UniFFI / JNI | Maven Central |
| C# | C ABI / P/Invoke | NuGet |

Binding choices are candidates, not finalized selections. Validate asynchronous operations, custom provider callbacks, selective provider installation, memory/lifecycle safety and packaging for each ecosystem. Document platform-specific constraints explicitly.

## 8.2 MVP Completion Criteria

- Usable SDKs in all seven target language ecosystems.
- Working Open Food Facts and USDA integrations.
- Shared data model and configurable data profiles/field selection.
- Independently installable provider packages or an equivalent validated selective-installation mechanism.
- Custom provider support, including consuming-language implementations as specified in FR-023.
- Working approved foundational functionality, subject to provider capabilities.
- Installation guides and usage examples for each SDK.
- Automated tests and platform compatibility checks.
- End-to-end integration validation with a standalone Flutter example app.

## 8.3 Development and Release Sequence

Development order is distinct from release scope: build the shared Rust core first, validate binding and provider-package architecture through prototypes (starting with Dart), then implement and test the other SDKs. The precise order of the remaining bindings is not yet fixed.

Keep the repository private throughout MVP development while maintaining public-ready code, documentation and repository hygiene. Publish the repository only after MVP completion and release readiness checks; this is a release policy, not authorization to change visibility automatically.

The expanded seven-ecosystem MVP increases implementation, packaging and testing effort. Resolve technical feasibility and platform restrictions before finalizing release commitments.
