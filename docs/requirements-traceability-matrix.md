# OpenFood SDK — Requirements Traceability Matrix

Status: Reconciled release-readiness traceability baseline (M12.1/M13.1 published; M12.2 reconciled under 2026-12-18 maintainer `v0.1.0` release-policy approval). Maps all 51 FR and 34 NFR identifiers from the approved requirements to detailed design sections, primary milestones and intended validation. Sections refer to System Design & Technical Specification. The original requirements and approved MVP scope remain authoritative, subject to the explicit 2026-12-18 maintainer release-policy decisions for `v0.1.0`: (a) physical Android ARM64 hardware and physical iOS native Release execution are deferred to `v0.1.x` (emulator/simulator evidence only in `v0.1.0`), and (b) minimum-runtime Policy Items #2–#6 are approved with explicit separation of empirically tested runtimes versus declared/binary-enforced compatibility floors. Consult the [implementation ledger](../IMPLEMENTATION_STATUS.md) and [M13.2 Publication Plan](m13-2-publication-plan.md) for executed checks, sealed evidence, and publication gates.

## Functional requirements

| ID | Requirement | Design sections | Primary milestones | Planned validation |
|---|---|---|---|---|
| FR-001 | Text Search | 6.2, 6.5–6.8; 7.3–7.5 | M03–M05 | Search/lookup/filter/pagination/batch fixtures; unsupported capabilities; partial batch failures |
| FR-002 | Barcode Search | 6.2, 6.5–6.8; 7.3–7.5 | M03–M05 | Search/lookup/filter/pagination/batch fixtures; unsupported capabilities; partial batch failures |
| FR-003 | ID Lookup | 6.2, 6.5–6.8; 7.3–7.5 | M03–M05 | Search/lookup/filter/pagination/batch fixtures; unsupported capabilities; partial batch failures |
| FR-004 | Filtered Search | 6.2, 6.5–6.8; 7.3–7.5 | M03–M05 | Search/lookup/filter/pagination/batch fixtures; unsupported capabilities; partial batch failures |
| FR-005 | Pagination | 6.2, 6.5–6.8; 7.3–7.5 | M03–M05 | Search/lookup/filter/pagination/batch fixtures; unsupported capabilities; partial batch failures |
| FR-006 | Batch Lookup | 6.2, 6.5–6.8; 7.3–7.5 | M03–M05 | Search/lookup/filter/pagination/batch fixtures; unsupported capabilities; partial batch failures |
| FR-007 | Schema Mapping | 5.1–5.10; 6.7; 7.6 | M02, M04–M05 | Mapping, units, nutrient equivalence, missing values, provenance and opt-in raw payload |
| FR-008 | Unit Conversion | 5.1–5.10; 6.7; 7.6 | M02, M04–M05 | Mapping, units, nutrient equivalence, missing values, provenance and opt-in raw payload |
| FR-009 | Nutrient Mapping | 5.1–5.10; 6.7; 7.6 | M02, M04–M05 | Mapping, units, nutrient equivalence, missing values, provenance and opt-in raw payload |
| FR-010 | Missing Data Handling | 5.1–5.10; 6.7; 7.6 | M02, M04–M05 | Mapping, units, nutrient equivalence, missing values, provenance and opt-in raw payload |
| FR-011 | Source Attribution | 5.1–5.10; 6.7; 7.6 | M02, M04–M05 | Mapping, units, nutrient equivalence, missing values, provenance and opt-in raw payload |
| FR-012 | Raw Data Access | 5.1–5.10; 6.7; 7.6 | M02, M04–M05 | Mapping, units, nutrient equivalence, missing values, provenance and opt-in raw payload |
| FR-013 | Result Aggregation | 4.9; 7.5, 7.8 | M03, M05 | Aggregation, GTIN conflict cases, custom ranking, partial results and provider metadata |
| FR-014 | Deduplication | 4.9; 7.5, 7.8 | M03, M05 | Aggregation, GTIN conflict cases, custom ranking, partial results and provider metadata |
| FR-015 | Result Ranking | 4.9; 7.5, 7.8 | M03, M05 | Aggregation, GTIN conflict cases, custom ranking, partial results and provider metadata |
| FR-016 | Partial Results | 4.9; 7.5, 7.8 | M03, M05 | Aggregation, GTIN conflict cases, custom ranking, partial results and provider metadata |
| FR-017 | Provider Metadata | 4.9; 7.5, 7.8 | M03, M05 | Aggregation, GTIN conflict cases, custom ranking, partial results and provider metadata |
| FR-018 | Provider Registration | 4.2–4.3; 6.1–6.3, 6.9; 7.1–7.2 | M03, M05–M11 | Registration/removal, capabilities, configuration, priority, host callbacks, toggle and lifetime |
| FR-019 | Provider Removal | 4.2–4.3; 6.1–6.3, 6.9; 7.1–7.2 | M03, M05–M11 | Registration/removal, capabilities, configuration, priority, host callbacks, toggle and lifetime |
| FR-020 | Provider Configuration | 4.2–4.3; 6.1–6.3, 6.9; 7.1–7.2 | M03, M05–M11 | Registration/removal, capabilities, configuration, priority, host callbacks, toggle and lifetime |
| FR-021 | Provider Capabilities | 4.2–4.3; 6.1–6.3, 6.9; 7.1–7.2 | M03, M05–M11 | Registration/removal, capabilities, configuration, priority, host callbacks, toggle and lifetime |
| FR-022 | Provider Priority | 4.2–4.3; 6.1–6.3, 6.9; 7.1–7.2 | M03, M05–M11 | Registration/removal, capabilities, configuration, priority, host callbacks, toggle and lifetime |
| FR-023 | Custom Provider | 4.2–4.3; 6.1–6.3, 6.9; 7.1–7.2 | M03, M05–M11 | Registration/removal, capabilities, configuration, priority, host callbacks, toggle and lifetime |
| FR-024 | Provider Toggle | 4.2–4.3; 6.1–6.3, 6.9; 7.1–7.2 | M03, M05–M11 | Registration/removal, capabilities, configuration, priority, host callbacks, toggle and lifetime |
| FR-025 | Unified Error Model | 4.4, 4.7; 6.4; 7.7–7.8 | M03, M05 | Typed errors, timeout/retry/fallback/circuit breaker/cancellation/rate-limit fixtures |
| FR-026 | Timeout | 4.4, 4.7; 6.4; 7.7–7.8 | M03, M05 | Typed errors, timeout/retry/fallback/circuit breaker/cancellation/rate-limit fixtures |
| FR-027 | Retry | 4.4, 4.7; 6.4; 7.7–7.8 | M03, M05 | Typed errors, timeout/retry/fallback/circuit breaker/cancellation/rate-limit fixtures |
| FR-028 | Fallback | 4.4, 4.7; 6.4; 7.7–7.8 | M03, M05 | Typed errors, timeout/retry/fallback/circuit breaker/cancellation/rate-limit fixtures |
| FR-029 | Circuit Breaker | 4.4, 4.7; 6.4; 7.7–7.8 | M03, M05 | Typed errors, timeout/retry/fallback/circuit breaker/cancellation/rate-limit fixtures |
| FR-030 | Cancellation | 4.4, 4.7; 6.4; 7.7–7.8 | M03, M05 | Typed errors, timeout/retry/fallback/circuit breaker/cancellation/rate-limit fixtures |
| FR-031 | Rate Limiting | 4.4, 4.7; 6.4; 7.7–7.8 | M03, M05 | Typed errors, timeout/retry/fallback/circuit breaker/cancellation/rate-limit fixtures |
| FR-032 | Response Caching | 4.8; 7.8 | M05 | Bounded permitted cache, TTL, invalidation and access isolation |
| FR-033 | Cache Expiration | 4.8; 7.8 | M05 | Bounded permitted cache, TTL, invalidation and access isolation |
| FR-034 | Cache Invalidation | 4.8; 7.8 | M05 | Bounded permitted cache, TTL, invalidation and access isolation |
| FR-035 | Custom Cache Storage | 4.8; 7.8 | Post-MVP | Custom storage contract and coalescing tests when implemented |
| FR-036 | Request Coalescing | 4.8; 7.8 | Post-MVP | Custom storage contract and coalescing tests when implemented |
| FR-037 | Cache Bypass | 4.8; 7.4 | M05 | Bypass cache and retrieve source |
| FR-038 | Language Preference | 4.10; 5.6; 7.4 | M04–M05 | Language/country overrides, localized fields and fallback without extra default calls |
| FR-039 | Country Preference | 4.10; 5.6; 7.4 | M04–M05 | Language/country overrides, localized fields and fallback without extra default calls |
| FR-040 | Localized Data | 4.10; 5.6; 7.4 | M04–M05 | Language/country overrides, localized fields and fallback without extra default calls |
| FR-041 | Language Fallback | 4.10; 5.6; 7.4 | M04–M05 | Language/country overrides, localized fields and fallback without extra default calls |
| FR-042 | Logging | 4.10; 7.8 | M05 | Significant events, log levels and redaction |
| FR-043 | Log Level | 4.10; 7.8 | M05 | Significant events, log levels and redaction |
| FR-044 | Custom Logger | 4.10; 7.8 | Post-MVP (advanced) | Custom logger and metrics extensions; retain basic MVP diagnostics |
| FR-045 | Request Metrics | 4.10; 7.8 | Post-MVP (advanced) | Custom logger and metrics extensions; retain basic MVP diagnostics |
| FR-046 | Provider Status | 4.10; 7.2 | M03, M05 | Known provider status without extra network calls |
| FR-047 | Default Configuration | 4.2, 4.10; 7.1, 7.8 | M03, M05 | Default/override validation, independent clients and safe close |
| FR-048 | Custom Configuration | 4.2, 4.10; 7.1, 7.8 | M03, M05 | Default/override validation, independent clients and safe close |
| FR-049 | Configuration Validation | 4.2, 4.10; 7.1, 7.8 | M03, M05 | Default/override validation, independent clients and safe close |
| FR-050 | Multiple Instances | 4.2, 4.10; 7.1, 7.8 | M03, M05 | Default/override validation, independent clients and safe close |
| FR-051 | Resource Management | 4.2, 4.10; 7.1, 7.8 | M03, M05 | Default/override validation, independent clients and safe close |

## Non-functional requirements

| ID | Requirement | Design sections | Primary milestones | Planned validation |
|---|---|---|---|---|
| NFR-001 | Low Latency | 4.2, 4.5, 4.8; 8.5 | M02–M05, M06–M12 | Release benchmarks, resource bounds, concurrency/non-blocking, package size and lazy initialization |
| NFR-002 | Memory Efficiency | 4.2, 4.5, 4.8; 8.5 | M02–M05, M06–M12 | Release benchmarks, resource bounds, concurrency/non-blocking, package size and lazy initialization |
| NFR-003 | CPU Efficiency | 4.2, 4.5, 4.8; 8.5 | M02–M05, M06–M12 | Release benchmarks, resource bounds, concurrency/non-blocking, package size and lazy initialization |
| NFR-004 | Concurrent Requests | 4.2, 4.5, 4.8; 8.5 | M02–M05, M06–M12 | Release benchmarks, resource bounds, concurrency/non-blocking, package size and lazy initialization |
| NFR-005 | Non-blocking I/O | 4.2, 4.5, 4.8; 8.5 | M02–M05, M06–M12 | Release benchmarks, resource bounds, concurrency/non-blocking, package size and lazy initialization |
| NFR-006 | Lightweight Distribution | 4.2, 4.5, 4.8; 8.5 | M02–M05, M06–M12 | Release benchmarks, resource bounds, concurrency/non-blocking, package size and lazy initialization |
| NFR-007 | Lazy Initialization | 4.2, 4.5, 4.8; 8.5 | M02–M05, M06–M12 | Release benchmarks, resource bounds, concurrency/non-blocking, package size and lazy initialization |
| NFR-008 | Fault Isolation | 4.2, 4.4–4.9; 8.1, 8.4, 8.6 | M02–M12 | Fault isolation, thread/memory safety, partial failures, semantic integrity, deterministic fixtures |
| NFR-009 | Thread Safety | 4.2, 4.4–4.9; 8.1, 8.4, 8.6 | M02–M12 | Fault isolation, thread/memory safety, partial failures, semantic integrity, deterministic fixtures |
| NFR-010 | Memory Safety | 4.2, 4.4–4.9; 8.1, 8.4, 8.6 | M02–M12 | Fault isolation, thread/memory safety, partial failures, semantic integrity, deterministic fixtures |
| NFR-011 | Graceful Degradation | 4.2, 4.4–4.9; 8.1, 8.4, 8.6 | M02–M12 | Fault isolation, thread/memory safety, partial failures, semantic integrity, deterministic fixtures |
| NFR-012 | Data Integrity | 4.2, 4.4–4.9; 8.1, 8.4, 8.6 | M02–M12 | Fault isolation, thread/memory safety, partial failures, semantic integrity, deterministic fixtures |
| NFR-013 | Predictable Behavior | 4.2, 4.4–4.9; 8.1, 8.4, 8.6 | M02–M12 | Fault isolation, thread/memory safety, partial failures, semantic integrity, deterministic fixtures |
| NFR-014 | Credential Security | 4.6; 6.4; 8.6; Security & License Compliance | M03–M12 | Credential redaction, HTTPS/TLS, invalid payloads, no telemetry, dependency audits |
| NFR-015 | Secure Transport | 4.6; 6.4; 8.6; Security & License Compliance | M03–M12 | Credential redaction, HTTPS/TLS, invalid payloads, no telemetry, dependency audits |
| NFR-016 | Input Validation | 4.6; 6.4; 8.6; Security & License Compliance | M03–M12 | Credential redaction, HTTPS/TLS, invalid payloads, no telemetry, dependency audits |
| NFR-017 | Privacy | 4.6; 6.4; 8.6; Security & License Compliance | M03–M12 | Credential redaction, HTTPS/TLS, invalid payloads, no telemetry, dependency audits |
| NFR-018 | Dependency Security | 4.6; 6.4; 8.6; Security & License Compliance | M03–M12 | Credential redaction, HTTPS/TLS, invalid payloads, no telemetry, dependency audits |
| NFR-019 | Platform Portability | 3.4; 7.9–7.10; 8.4, 8.8 | M06–M12 | Supported platform matrix, parity, API/ABI and schema compatibility |
| NFR-020 | Language Support | 3.4; 7.9–7.10; 8.4, 8.8 | M06–M12 | Supported platform matrix, parity, API/ABI and schema compatibility |
| NFR-021 | Behavioral Consistency | 3.4; 7.9–7.10; 8.4, 8.8 | M06–M12 | Supported platform matrix, parity, API/ABI and schema compatibility |
| NFR-022 | Backward Compatibility | 3.4; 7.9–7.10; 8.4, 8.8 | M06–M12 | Supported platform matrix, parity, API/ABI and schema compatibility |
| NFR-023 | Modularity | 3.2–3.3; 4.1; 6.9; 7.10; 8.1 | M01–M12 | Dependency graph, isolated providers, dependency review, testability, SemVer and extensibility |
| NFR-024 | Provider Independence | 3.2–3.3; 4.1; 6.9; 7.10; 8.1 | M01–M12 | Dependency graph, isolated providers, dependency review, testability, SemVer and extensibility |
| NFR-025 | Dependency Minimization | 3.2–3.3; 4.1; 6.9; 7.10; 8.1 | M01–M12 | Dependency graph, isolated providers, dependency review, testability, SemVer and extensibility |
| NFR-026 | Testability | 3.2–3.3; 4.1; 6.9; 7.10; 8.1 | M01–M12 | Dependency graph, isolated providers, dependency review, testability, SemVer and extensibility |
| NFR-027 | Semantic Versioning | 3.2–3.3; 4.1; 6.9; 7.10; 8.1 | M01–M12 | Dependency graph, isolated providers, dependency review, testability, SemVer and extensibility |
| NFR-028 | Extensibility | 3.2–3.3; 4.1; 6.9; 7.10; 8.1 | M01–M12 | Dependency graph, isolated providers, dependency review, testability, SemVer and extensibility |
| NFR-029 | Zero Configuration | 4.10; 7.7–7.10; 8.8; 9.5 | M05–M12 | Default configuration, idiomatic APIs, error clarity, documentation, examples and clean package installation |
| NFR-030 | Documentation | 4.10; 7.7–7.10; 8.8; 9.5 | M05–M12 | Default configuration, idiomatic APIs, error clarity, documentation, examples and clean package installation |
| NFR-031 | Idiomatic API | 4.10; 7.7–7.10; 8.8; 9.5 | M05–M12 | Default configuration, idiomatic APIs, error clarity, documentation, examples and clean package installation |
| NFR-032 | Error Clarity | 4.10; 7.7–7.10; 8.8; 9.5 | M05–M12 | Default configuration, idiomatic APIs, error clarity, documentation, examples and clean package installation |
| NFR-033 | Distribution | 4.10; 7.7–7.10; 8.8; 9.5 | M05–M12 | Default configuration, idiomatic APIs, error clarity, documentation, examples and clean package installation |
| NFR-034 | Examples | 4.10; 7.7–7.10; 8.8; 9.5 | M05–M12 | Default configuration, idiomatic APIs, error clarity, documentation, examples and clean package installation |

## Evidence and status management

At milestone planning, map the applicable entries to concrete task IDs and acceptance tests. At completion, record test results, commits or reproducible evidence; do not mark a requirement passed solely because the design or a prototype is approved. Under the staged release model, M12.1 closed pre-publication security, privacy, documentation, manifest, versioning, and public-CI-hardening gates for the `0.1.0-beta.1` public beta (M13.1), and M12.2 reconciled all `39/39` multi-architecture, combined 6-ABI Rust-free, multi-CPython (`41/41`), and 4-browser live public HTTPS staging gates under the 2026-12-18 maintainer `v0.1.0` policy (deferring physical Android ARM64 and physical iOS native Release execution to `v0.1.x` and approving Policy Items #2–#6 with explicit tested-versus-declared separation). Track platform-specific restrictions explicitly and retain the approved post-MVP boundaries. See [Implementation Roadmap](implementation-roadmap.md), [M13.2 Publication Plan](m13-2-publication-plan.md), [Testing & CI/CD Design](testing-ci-cd-design.md), [FR](functional-requirements.md) and [NFR](non-functional-requirements.md).
