# OpenFood SDK — MVP Scope

Status: Approved, 2026-11-24. The first public release must cover all seven target language ecosystems. Binding paths are approved; final supported platform combinations and production packaging require implementation validation.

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

| Language | Approved binding technology | Intended distribution |
|---|---|---|
| Rust | Native Rust API | crates.io |
| Dart / Flutter | Flutter Rust Bridge | pub.dev |
| Python | PyO3 | PyPI |
| JavaScript / TypeScript | NAPI-RS / wasm-bindgen | npm |
| Swift | UniFFI | Swift Package Manager |
| Kotlin / Java | UniFFI (language adapters as needed) | Maven Central |
| C# | C ABI / P/Invoke | NuGet |

Binding choices are approved in [Public API Design §7.9](public-api-design.md#79-language-specific-api-design) and supported by the [binding PoC](binding-packaging-poc.md). Validate production asynchronous operations, custom provider callbacks, selective provider installation, memory/lifecycle safety and packaging for each ecosystem as ordinary implementation acceptance work. Document platform-specific constraints explicitly.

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

Development order is distinct from release scope. The binding and provider-package architecture PoC is complete. Build the shared Rust core first, validate contracts early, implement Dart/Flutter next and then the remaining SDKs according to the approved [Implementation Roadmap](implementation-roadmap.md). Subsequent binding order may be adjusted to technical dependencies; all seven ecosystems remain in the MVP.

Keep the repository private throughout MVP development while maintaining public-ready code, documentation and repository hygiene. Publish the repository only after MVP completion and release readiness checks; this is a release policy, not authorization to change visibility automatically.

The expanded seven-ecosystem MVP increases implementation, packaging and testing effort. Resolve technical feasibility and platform restrictions before finalizing release commitments.
