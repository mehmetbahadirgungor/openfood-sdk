# OpenFood SDK — Provider Implementation Design

Status: Approved — System Design & Technical Specification, phase 6. This document refines the [conceptual provider architecture](provider-architecture.md), [core architecture](core-architecture-design.md) and [common data model specification](common-data-model-specification.md). It records design decisions, not implemented or fully validated integrations. Final API signatures belong to phase 7.

## 6.1 Provider Interface

All official and custom providers implement the same FoodProvider contract.

| Operation | Responsibility |
|---|---|
| id() | Identify the registered provider |
| capabilities() | Report operations, features and constraints |
| search() | Retrieve matching foods |
| get_by_barcode() | Retrieve records matching a barcode |
| get_by_id() | Retrieve a source record by its external identifier |
| get_batch() | Retrieve multiple records |

Data retrieval operations are asynchronous and return normalized Food records with appropriate result and error metadata. Not every provider must implement every retrieval operation. Use a dynamically dispatchable Rust abstraction; async-trait is a candidate, not a pinned implementation choice. Account for native thread safety and browser-local futures rather than imposing native Send assumptions on WASM. Consumers may implement providers in their own SDK language. Exact signatures, return types and callback contracts remain for phase 7.

## 6.2 Provider Capabilities

| Capability | Meaning |
|---|---|
| text_search | Search using food names or other text |
| barcode_lookup | Retrieve by barcode |
| id_lookup | Retrieve by external source ID |
| batch_lookup | Retrieve multiple source records |
| pagination | Paginated retrieval |
| field_selection | Upstream field projection |
| filters | Supported source-specific filtering |
| localization | Supported language and country preferences |

Expose capabilities and provider constraints, such as maximum page and batch sizes, to consumers and the routing layer. Distinguish native upstream support from SDK-emulated functionality. Avoid unsupported requests; a provider without native batching may still participate in controlled SDK-level batch retrieval. Do not advertise unsupported filters, localization or network savings. Capabilities describe supported behavior, not a guarantee of current availability or field completeness.

## 6.3 Provider Configuration

| Conceptual setting | Purpose |
|---|---|
| api_key | Credentials where required |
| base_url | Default or consumer-configured compatible endpoint |
| timeout | Request timeout |
| retry_policy | Eligible retry behavior |
| rate_limit | Upstream request quota policy |
| cache_policy | Permitted cache policy |
| priority | Registry/ranking priority |
| enabled | Registry eligibility |

Provide provider-specific defaults and additional provider-specific configuration. Consumers supply only required settings for ordinary use. Validate configuration; allow overrides without violating known upstream limits. Keep settings, credentials and access-scoped state independent by default. Do not log credentials. Registry settings and transport policies are coordinated with the existing core; this table does not require all settings to be stored on the provider object itself. Consumer-managed compatible endpoints may support CORS or credential handling; no mandatory OpenFood proxy.

## 6.4 HTTP Transport & Policy Integration

Official providers use the shared HTTP transport: Reqwest/Rustls on native targets and browser Fetch on WASM. Custom providers can use it, their own network stack, or a non-network data source such as SQLite.

- Shared infrastructure manages connection reuse where supported, timeout, cancellation, retry and rate-limit mechanisms.
- Providers define upstream endpoints, parameters, credentials, response handling and provider-specific normalization/error mapping.
- Count every actual upstream HTTP attempt, including retries and subrequests, against applicable limits. Coordinate policy layers to avoid duplicate retries or rate limiting.
- Scope credentials to authorized destinations; respect browser limitations and avoid leaking credentials through logs or redirects.
- Retain core-level resilience, cache and outcome semantics for custom providers without assuming that all their internal I/O can be observed or controlled by the shared transport.
- No centralized quota tracker or mandatory shared service; local limiting cannot guarantee compliance across unrelated clients sharing an upstream quota.

## 6.5 Open Food Facts (OFF)

### Endpoint plan

| Operation | Planned path | Evidence / limitations |
|---|---|---|
| Text search | Search-a-licious /search | Live search and pagination metadata observed |
| Structured filtering | Search-a-licious or Product Opener /api/v2/search according to supported filters | v2 documented; live attempt returned 503 |
| Barcode and source-ID retrieval | Product Opener API v3.6 product endpoint | Detailed nutrition responses observed in phase 5 |
| Batch retrieval | Prefer a documented compatible batch path if available and validated; otherwise bounded individual lookups | Multi-barcode v2 query behavior unverified |

Design against documented response contracts, not transient service failures. Search-a-licious supplies indexed search fields; Product Opener v3.6 supplies richer product data. Honor requested data profiles, do not automatically fetch detail for every Basic search result, and avoid unnecessary requests. The exact nutrition-enrichment strategy, including whether a reliable batch path is available, remains a validation item. If individual detail calls are necessary, respect quota, cancellation and partial outcomes; never fabricate absent values or hide enrichment failures.

### Observed API evidence

User-executed terminal tests during the design discussion (not new automated integration tests):

- GET https://search.openfoodfacts.org/search with q=nutella, page_size=3 and selected fields returned 392 matching records, three hits, page=1, page_count=131, is_count_exact=true, timed_out=false. Hits contained code, product_name, brand tags, selected serving metadata and _score. Neither nutrition nor nutriments appeared in the three returned hits.
- Separate code queries for Nutella (3017620422003) and Coca-Cola Original (5449000000996) returned one hit each with nutrition_data_per=100g but no requested nutriments. The richer v3.6 product responses for these records were observed previously (phase 5). This is evidence of missing search output, not proof that every indexed record lacks nutrient data.
- The public Search-a-licious configuration defines eleven numeric nutriments fields: kcal, kJ, fat, saturated fat, carbohydrates, sugars, proteins, fiber, salt, sodium and alcohol. It does not establish that those fields are populated or returned by the deployed API. The richer v3 nutrition sets are not verified in search output.
- Legacy /cgi/search.pl text search returned HTTP 503. A v2 /search attempt with code=3017620422003,5449000000996 returned 503, including after the user's local Zapret service was stopped. These failures do not prove the supplied multi-code parameter is supported or unsupported. The exact multi-code syntax and response contract must be verified before adopting batching.
- Search results included recent last_modified_t values; this suggests some newer indexed data exists, not proof that all indexing delays are resolved.

### Mapping

| OFF source | Common model |
|---|---|
| code | external_id; valid normalized GTIN where applicable |
| product_name | name |
| brands | brands (interpret endpoint-specific string or tag-array format) |
| categories_tags or equivalent indexed categories | source categories |
| nutrition.aggregated_set | provider-recommended NutritionSet |
| nutrition.input_sets | alternative NutritionSet records |
| legacy nutriments, where returned | compatible NutritionSet with verified basis and units |
| serving_size, serving_quantity, serving_quantity_unit and serving input sets | serving information when reliably defined |
| ingredients | ingredients |
| allergens_tags / traces_tags | allergens / possible traces |
| last_modified_t | source update timestamp |

Retain source qualifications and multiple reference bases as specified in phase 5. Do not infer serving mass from ambiguous text or assume a legacy _100g key necessarily establishes a mass basis for all liquids. Preserve source-specific tag meaning; do not treat the Search-a-licious brand array as identical to the product API's brand string. Missing source names, classification and incomplete record handling require validation.

### Usage and access

Read-only MVP integration. Reading does not require an API key; identify applications with an appropriate User-Agent where supported, respecting browser constraints. Follow provider-published endpoint-specific limits (design discussion values: 15 product requests/minute and 10 Product Opener searches/minute per IP; re-check applicable current limits before implementation). Search-a-licious-specific quota remains unverified. No automatic per-keystroke upstream search. Honor data licensing and separate image licensing/attribution. Use staging where practical for tests and limited production validation when required.

References: [OFF API introduction](https://openfoodfacts.github.io/openfoodfacts-server/api/), [v2 search contract](https://openfoodfacts.github.io/documentation/docs/Product-Opener/v2/search/get-search/), [API changelog](https://openfoodfacts.github.io/openfoodfacts-server/api/ref-api-and-product-schema-change-log/), [Search-a-licious API](https://openfoodfacts.github.io/search-a-licious/users/ref-openapi/), [index configuration](https://github.com/openfoodfacts/search-a-licious/blob/main/data/config/openfoodfacts.yml), [nutrient field issue](https://github.com/openfoodfacts/search-a-licious/issues/357), [index freshness issue](https://github.com/openfoodfacts/search-a-licious/issues/469).

## 6.6 USDA FoodData Central (FDC)

Support Foundation Foods, SR Legacy, Branded Foods and FNDDS (Survey Foods) in the MVP.

| Operation | Planned path |
|---|---|
| Text search | /fdc/v1/foods/search |
| ID lookup | /fdc/v1/food/{fdcId} |
| Barcode lookup | Search and verify exact normalized GTIN against returned source records |
| Batch ID lookup | /fdc/v1/foods |
| Pagination | Source search pagination |

Barcode matching is an SDK-supported lookup strategy, not a dedicated upstream barcode endpoint or guaranteed exhaustive GTIN index. Preserve fdcId as source record identity and gtinUpc only when valid. Map descriptions, branded metadata, nutrients and servings into the common Food model, preserving differing dataset semantics. Distinguish detail nutrient objects from search nutrient representations and preserve nutrient identity, measurement basis, source and derivation when available.

Documented planning constraints: up to 20 IDs per batch request, up to 200 results per search page, and up to 25 nutrient numbers for endpoints supporting that selector. Do not assume nutrient selectors work for every endpoint. Require consumer-provided API credentials for ordinary use. Default API quota: 1,000 requests/hour; DEMO_KEY has 30 requests/hour and 50/day per IP. Respect returned quota information and current limits. Data are CC0; preserve USDA attribution. Confidential credentials should not be embedded in browser code.

The USDA contract is documented, but no live USDA acceptance test was completed in this phase. Verify exact barcode behavior, search/detail parity, nutrient units and bases, batch results, limits and dataset mappings in integration testing.

References: [FDC API guide and OpenAPI specification](https://fdc.nal.usda.gov/api-guide/), [FDC data documentation](https://fdc.nal.usda.gov/), [Foundation Foods](https://fdc.nal.usda.gov/Foundation_Foods_Documentation/), [Branded Foods](https://fdc.nal.usda.gov/GBFPD_Documentation/).

## 6.7 Nutrient Mapping & Normalization

Maintain a common NutrientRegistry in the shared Rust code. Every standard nutrient has a stable identifier and canonical measurement unit. Provider-specific mapping tables reside in their own provider modules. All standardized nutrients expose type-safe getters in all SDK ecosystems, backed by the dynamic nutrient collection rather than duplicate storage. Preserve unmapped nutrient identities and units in provider-specific namespaces.

Illustrative mappings (not a complete registry):

| Common ID | OFF ID | USDA nutrient ID |
|---|---|---|
| protein | proteins | 1003 |
| fat | fat | 1004 |
| energy_kcal | energy-kcal | 1008 (only when scientifically appropriate) |
| vitamin_c | vitamin-c | 1162 |
| calcium | calcium | 1087 |

Map only scientifically equivalent nutrient concepts. Distinguish differing energy calculation methods and source-specific nutrient definitions; do not map merely by similar names. Convert compatible units, e.g. 0.03 g vitamin C to 30 mg, without altering the reference basis. Preserve reported/calculated/estimated qualifiers; no missing-value zero fill or mass-volume assumptions. The exact registry, canonical units, full mapping tables and classification rules remain implementation/validation deliverables; no claim of complete mapping coverage.

## 6.8 Pagination & Batch Operations

Default page size: 20, configurable. Adapt pagination and page limits to each provider; maintain separate pagination state for each selected provider. Fetch additional pages only when requested and avoid loading all results into memory. Preserve outcome metadata and the distinction between failed requests and empty results. Deduplication and ranking follow phase 4; exact cross-page merging and cursor/session semantics remain for public API design.

Split batch requests into upstream-supported chunks (e.g. USDA 50 IDs as 20+20+10). If native batching is unsupported, use bounded individual retrieval with configured policies. Preserve successful results when a chunk or individual item fails. Avoid redundant requests and enforce resource bounds. OFF native batch support remains unverified. Exact method names, result ordering, duplicates and per-item failure representation remain for phase 7.

## 6.9 Custom Provider Implementation

Support consuming-language provider implementations in all seven target ecosystems. Official and third-party providers share the same contract and can be independently distributed within compatible contract versions.

- Register/remove existing provider instances at runtime without modifying or republishing the core.
- Removed providers receive no new calls; retained in-flight references complete safely or follow the approved cancellation policy.
- Translate host-language errors into typed SDK outcomes; catch exceptions at callback boundaries, rather than allowing exceptions to cross unsafe FFI boundaries.
- Support local or remote sources; shared HTTP is optional.
- Maintain safe ownership, asynchronous behavior, target-specific threading and platform constraints.
- Do not imply downloading or executing arbitrary Rust code at runtime.

The [binding PoC](binding-packaging-poc.md) demonstrates relevant packaging, callbacks and lifecycle mechanisms on the recorded targets, including the completed native Intel Dart validation (commit c98b04f). These results do not replace testing the final provider API or physical-device release candidates.

### Rust provider contract

The `openfood-provider` crate exposes dynamically dispatched `FoodProvider`
implementations. Use `#[async_trait]` for native providers and
`#[async_trait(?Send)]` for browser providers. Each call receives resolved
options and a cooperative cancellation token. Search cursors are opaque and
remain scoped to the provider instance. Batch responses preserve input order
and one outcome per input, including repeated IDs. A successful lookup can
return no matches. Search and barcode lookup can preserve matches alongside an
error from later work on the same provider.

Capabilities describe the filters, preferences, upstream field selection and
native or emulated batch support. Retention and raw input permissions default
to disabled unless the provider grants them. Custom providers can use local
data or an injected `HttpTransport`. The transport contract accepts validated
HTTPS requests, requires bounded responses and safe cancellation, disables
automatic redirects, and keeps credentials, URLs and payload contents out of
debug output.

### Official Rust adapters

The separately packaged `openfood-off` and `openfood-usda` crates use the same
core registry and HTTPS transport. For supported operations, see the
[OFF](../crates/providers/openfood-off/README.md) and
[USDA](../crates/providers/openfood-usda/README.md) guides.

OFF uses Search-a-licious POST and Product Opener v3.6 lookup. OFF search
applies explicit country filters. The country preference applies to the
compatible product detail parameter. Search enrichment is capped at four
detail requests per page, and the provisional search quota is separate from
the documented product quota. [OFF API documentation](https://openfoodfacts.github.io/openfoodfacts-server/api/) · [Search-a-licious API](https://openfoodfacts.github.io/search-a-licious/users/ref-openapi/)

USDA uses FoodData Central search, detail and native batches. The adapter
verifies barcode equality against checked GTINs in Branded Foods results and
limits pagination for that lookup. The shared transport observes the source's
rate-limit responses, including a report of zero remaining requests. The
registry preserves distinct Atwater energy methods and only uses the
carbohydrate-by-difference identity where the dataset documents that method.
[USDA API contract](https://fdc.nal.usda.gov/api-guide/) · [Foundation Foods nutrient methods](https://fdc.nal.usda.gov/Foundation_Foods_Documentation/)

## Completion and outstanding validation

All nine phase 6 design decisions are approved. Documented API contracts guide the architecture even during upstream outages. The following remain explicitly open, not failed design decisions or claimed implementation successes:

- OFF search nutrient availability, endpoint-specific quotas, reliable multi-product retrieval syntax/behavior, profile-based enrichment strategy and repeat v2/legacy search tests when available.
- USDA live integration checks, dataset-specific mappings and exact barcode behavior.
- Complete nutrient registry and mappings, classification, source/reference conversion rules and representative fixtures.
- Final public types, async/callback signatures, pagination/batch outcome contracts, precise policy defaults and final platform/release validation.

Proceed to phase 7: Public API Design. No production code or CI changes are included.
