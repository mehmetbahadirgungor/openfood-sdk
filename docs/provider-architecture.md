# OpenFood SDK — Provider Architecture

Status: Approved conceptual architecture, 2026-11-24. Concrete Rust interfaces, packaging and cross-language compatibility remain subject to technical validation.

## 5.1 Provider Modularity
Each provider is an independent module implementing a shared FoodProvider contract. The core owns common models, orchestration, resilience, caching and aggregation. Providers adapt their individual upstream sources to the shared model. Built-in and community providers use the same contract.

## 5.2 Selective Provider Installation
Consumers should only include provider implementations they intend to use. Avoid bundling all providers into every SDK. Rust Cargo features or separate provider crates and language-specific provider packages are candidate distribution mechanisms; validate how separate native modules can share a core instance and register safely before finalizing each binding's packaging.

Intended package names:

| Ecosystem | Core | OFF | USDA |
|---|---|---|---|
| Rust (crates.io) | openfood | openfood-off | openfood-usda |
| Dart (pub.dev) | openfood | openfood_off | openfood_usda |
| Python (PyPI) | openfood | openfood-off | openfood-usda |
| JavaScript/TypeScript (npm) | openfood | openfood-off | openfood-usda |
| C# (NuGet) | OpenFood | OpenFood.OFF | OpenFood.USDA |
| Swift (SPM) | OpenFood | OpenFoodOFF | OpenFoodUSDA |
| Kotlin/Java (Maven) | openfood | openfood-off | openfood-usda |

On 2026-11-24 the consumer checked all 15 names in the first five registries; their package/index endpoints returned HTTP 404. This indicates no published record was found, not guaranteed publishing rights or reservation status. Swift and Maven naming and distribution are provisional.

## 5.3 Provider Interface
Conceptual operations (not final signatures):

| Operation | Purpose |
|---|---|
| id() | Identify the registered provider. |
| capabilities() | Declare supported operations and relevant constraints. |
| search() | Search by text, with supported filters and pagination. |
| get_by_barcode() | Retrieve by barcode. |
| get_by_id() | Retrieve by provider record identifier. |
| get_batch() | Retrieve multiple records. |

Providers need not support every operation; the core checks capabilities before issuing requests. Providers own upstream communication, authentication, source-specific normalization and error mapping. Common policy belongs to the core. New provider implementations can be registered without changing core code, including custom providers in consuming languages subject to binding validation.

## 5.4 Responsibility Separation
| Core | Provider |
|---|---|
| Common data model and shared normalization utilities | Provider-specific schema and nutrient mapping |
| Registration, removal, configuration lifecycle and routing | Declare capabilities and provider-specific constraints |
| Caching, retries, timeout and rate-limiting policy | Construct and execute upstream operations, authentication |
| Result ranking, deduplication and aggregation | Map upstream errors and expose relevant status/metadata |

Provider-specific rules are declared by providers; reusable mechanisms are managed by the core where practical. Technical design must define policy boundaries for provider operations that perform multiple upstream requests, avoiding double retry and rate-limit enforcement.

## 5.5 Provider Independence
- Providers do not depend on one another.
- The core does not depend on concrete provider implementations.
- Providers can be developed, tested, released and updated independently within compatible contract versions.
- Adding an independently distributed provider should not require republishing the core.
- Official and community providers use the same contract.
- No runtime downloading/execution of arbitrary Rust code is implied by provider registration.

## 5.6 HTTP Transport
Provide an optional shared HTTP transport backed by an existing HTTP library, not a new HTTP implementation. Reuse connections and pools, provide request/response handling, timeout/cancellation and common network error handling. Providers retain control of endpoints, headers, credentials and request parameters.

Custom providers may use their own HTTP stack or non-HTTP sources (e.g. local SQLite). Shared transport is optional and must not constrain the provider interface to HTTP. Keep credentials and authorization scoped appropriately. Exact transport interface and its integration with core resilience policies are deferred to technical design.

## Deferred technical decisions
Validate selective installation and registration across bindings; choose concrete Rust trait signatures, async/thread-safety requirements, registry and operation lifecycles, provider capability representation, pagination and batch semantics, HTTP implementation and policy boundaries. Validate async Dart-to-Rust custom providers with a proof of concept as previously agreed.
