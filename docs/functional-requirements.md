# OpenFood SDK — Functional Requirements

Status: Approved requirements, 2026-11-24. API signatures, implementation algorithms and final MVP boundaries are not yet specified.

## 2.1 Food Retrieval
| ID | Requirement | Description |
|---|---|---|
| FR-001 | Text Search | Search foods by name. |
| FR-002 | Barcode Search | Retrieve products by barcode. |
| FR-003 | ID Lookup | Retrieve a record by its provider-specific identifier. |
| FR-004 | Filtered Search | Support filters such as brand, category and country where available. |
| FR-005 | Pagination | Retrieve paginated results. |
| FR-006 | Batch Lookup | Retrieve multiple records in one SDK call. |

### 2.1.1 Provider Selection
Support explicit single-provider selection, explicit multi-provider selection and automatic provider selection based on capabilities and routing rules. Independently selected providers may be queried concurrently. Never claim an unsupported provider capability.

## 2.2 Data Normalization
| ID | Requirement | Description |
|---|---|---|
| FR-007 | Schema Mapping | Map upstream data structures to a shared model. |
| FR-008 | Unit Conversion | Normalize compatible measurement units. |
| FR-009 | Nutrient Mapping | Map equivalent nutrient names and identifiers across providers. |
| FR-010 | Missing Data Handling | Represent missing values as null/absent, never as zero. |
| FR-011 | Source Attribution | Preserve the original provider and provenance. |
| FR-012 | Raw Data Access | Allow optional access to original provider responses. |

Preserve data semantics and access to provider-specific fields. Do not invent missing values or conflate scientifically distinct nutrients. Keep per-100-g, per-100-mL and serving bases distinct. Exact model and conversion rules will be defined in stage 4.

## 2.3 Result Aggregation
| ID | Requirement | Description |
|---|---|---|
| FR-013 | Result Aggregation | Collect normalized results from multiple providers in one result list. |
| FR-014 | Deduplication | Optionally deduplicate identical provider IDs and group matching standardized GTINs. |
| FR-015 | Result Ranking | Allow developers to choose or customize ordering. |
| FR-016 | Partial Results | Return successful results when other providers fail. |
| FR-017 | Provider Metadata | Report which providers succeeded or failed. |

### 2.3.1 Deduplication
Only two identity mechanisms are accepted: same provider plus same record ID, and same valid normalized GTIN. Do not infer identity from name, brand, quantity or semantic similarity. Preserve separate source records and nutrient values within GTIN groups, and do not automatically group contradictory records. Barcode-less records remain distinct across sources. Deduplication can be disabled.

### 2.3.2 Ranking
Provide Default, ProviderPriority, Relevance, DataCompleteness, Custom and None strategies (conceptual names, not finalized API). Developers choose the strategy and may supply their own algorithm. Cross-language custom ranking is a target subject to binding validation. Default ranking algorithm is deferred to technical design.

## 2.4 Provider Management
| ID | Requirement | Description |
|---|---|---|
| FR-018 | Provider Registration | Register available provider instances at runtime. |
| FR-019 | Provider Removal | Unregister providers at runtime; no new queries target removed providers. |
| FR-020 | Provider Configuration | Configure credentials, endpoints, timeouts and provider-specific settings. |
| FR-021 | Provider Capabilities | Expose supported operations and avoid unsupported requests. |
| FR-022 | Provider Priority | Configure provider priorities. |
| FR-023 | Custom Provider | Allow consumers to implement and register their own provider without changing the SDK core. |
| FR-024 | Provider Toggle | Enable or disable providers without unregistering them. |

Runtime registration refers to registering existing objects, not downloading and executing code. Support local or remote custom data sources. Target custom providers written in consuming languages, not just Rust. Validate asynchronous Dart–Rust callbacks via PoC, then validate each additional binding separately. Handle concurrent queries and lifecycle safely.

## 2.5 Error Handling & Resilience
| ID | Requirement | Description |
|---|---|---|
| FR-025 | Unified Error Model | Map provider errors to a common error model. |
| FR-026 | Timeout | Bound request waiting time. |
| FR-027 | Retry | Retry transient failures according to configurable policy. |
| FR-028 | Fallback | Use an appropriate alternative provider when permitted. |
| FR-029 | Circuit Breaker | Temporarily suspend requests to repeatedly failing providers. |
| FR-030 | Cancellation | Allow cancellation of in-flight queries. |
| FR-031 | Rate Limiting | Manage SDK-generated requests and provider rate-limit responses. |

Expose failures; distinguish empty results from failed queries. Retry, timeout and fallback are configurable. Do not retry permanent failures such as invalid credentials. Do not switch away from an explicitly selected single provider without permission. Honor Retry-After when supplied. No cross-device or cross-instance quota tracking or mandatory centralized quota system.

## 2.6 Caching & Request Optimization
| ID | Requirement | Description |
|---|---|---|
| FR-032 | Response Caching | Default to bounded in-memory caching when permitted by the provider. |
| FR-033 | Cache Expiration | Supply configurable default TTLs, including provider-specific settings. |
| FR-034 | Cache Invalidation | Allow consumers to clear cached data. |
| FR-035 | Custom Cache Storage | Support consumer-defined storage adapters (post-MVP). |
| FR-036 | Request Coalescing | Automatically combine concurrent equivalent requests (post-MVP). |
| FR-037 | Cache Bypass | Allow a request to bypass the cache and query the source. |

Zero-configuration defaults; caching can be disabled. Persistent storage is optional. Bound memory usage, isolate cache by credential/access scope and never cache error responses as valid food data. Respect provider caching restrictions. Custom storage may use SQLite, Redis or other consumer-defined mechanisms without requiring built-in integrations.

## 2.7 Localization
| ID | Requirement | Description |
|---|---|---|
| FR-038 | Language Preference | Configure preferred query/result language. |
| FR-039 | Country Preference | Prioritize products from a preferred country where supported. |
| FR-040 | Localized Data | Expose available localized provider fields. |
| FR-041 | Language Fallback | Return available original-language data when preferred language is unavailable. |

Language and country preferences are optional and overridable per query. Forward preferences where supported. Fallback is enabled by default, can be disabled, and supports consumer-defined language priority. Report actual returned language if known. Do not translate queries or data, fabricate language support or make extra API calls by default for localization.

## 2.8 Observability & Diagnostics
| ID | Requirement | Description |
|---|---|---|
| FR-042 | Logging | Log significant SDK events. |
| FR-043 | Log Level | Support Debug, Info, Warning, Error and None levels. |
| FR-044 | Custom Logger | Allow consumer-provided logging integration. Advanced functionality is post-MVP. |
| FR-045 | Request Metrics | Expose request latency, success rates and cache metrics. Advanced functionality is post-MVP. |
| FR-046 | Provider Status | Expose known provider status. |

Zero-config defaults; logging can be disabled. Never log API keys or sensitive data. Collect diagnostics without additional provider requests. No centralized telemetry or usage tracking.

## 2.9 SDK Configuration & Lifecycle
| ID | Requirement | Description |
|---|---|---|
| FR-047 | Default Configuration | Use sensible defaults for optional settings. |
| FR-048 | Custom Configuration | Permit overrides. |
| FR-049 | Configuration Validation | Detect missing or invalid configuration. |
| FR-050 | Multiple Instances | Allow independent SDK instances in one application. |
| FR-051 | Resource Management | Safely release connections, caches and other resources. |

Provider configuration and cache state are independent across instances by default. No mandatory tuning of cache, timeout, retries, ranking or rate limiting for ordinary use. Provider-specific required credentials/configuration must still be supplied.
