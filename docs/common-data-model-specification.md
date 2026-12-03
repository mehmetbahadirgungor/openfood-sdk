# OpenFood SDK — Common Data Model Specification

Status: Approved, 2026-11-27. System Design & Technical Specification, phase 5. This document refines the approved [conceptual model](common-data-model.md). Field names and examples describe the intended model; final language-specific API signatures belong to phase 7.

## 5.1 Food Entity & Identity

Use one provider-agnostic Food model. The minimum required record includes provider_id, external_id, name and retrieval provenance; other groups are optional and selectable.

| Field | Type | Required |
|---|---|---|
| provider_id | String | Yes |
| external_id | String | Yes |
| gtin | String | No |

The pair (provider_id, external_id) identifies a source record. There is no centrally assigned product ID. Preserve leading zeros. Validate standardized GTINs and normalize them to 14 digits; do not treat arbitrary source product codes as GTINs. Barcode-less foods are supported. Deduplication follows the approved [core architecture](core-architecture-design.md#49-aggregation-deduplication--ranking); separate provider records and nutrient values remain intact.

## 5.2 Description & Classification

| Field | Type | Required |
|---|---|---|
| name | String | Yes |
| description | String | No |
| brands | List<String> | No |
| manufacturer | String | No |
| food_type | FoodType enum | No |
| categories | List<String> | No |
| tags | List<String> | No |

FoodType values: Generic, Branded, Prepared, Restaurant, Supplement, Other, Unknown. Use Unknown when a source type cannot be reliably classified; do not guess. Classification rules for overlapping types are to be validated against actual provider data in phase 6. Preserve source categories and tags and their provenance; do not introduce a universal category taxonomy.

## 5.3 Nutrition & Nutrient Identity

Nutrition uses a dynamic collection keyed by normalized nutrient identity, grouped into NutritionSet records (see 5.4). Each nutrient carries its identity, numeric value and unit, with source information and qualifications when available.

- Maintain a common nutrient registry and provider-specific identifier mappings.
- Map only scientifically equivalent nutrients, and convert only compatible units.
- Preserve unfamiliar nutrient identities in provider-specific namespaces rather than silently discarding them.
- Provide idiomatic type-safe getters for **every standardized nutrient** in the registry, backed by the same dynamic collection without duplicate storage.
- Retain dynamic lookup for nonstandard or provider-specific nutrient identities.
- Missing values are absent/null, never fabricated or zero-filled. An explicit zero is distinct from an unknown value.
- The exact nutrient registry and mapping coverage will be established against actual provider data in phase 6.

Illustrative Dart access: `food.nutrition.per100g?.protein`, `food.nutrition.per100ml?.vitaminB12`. The public API and naming conventions are finalized in phase 7.

## 5.4 Units & Reference Bases

### 5.4.1 Units

Support compatible mass, volume, energy and other nutrient measurement units (e.g. g, mg, µg, kcal, kJ, IU). Unit is an extensible immutable value object, **not a closed enum**, with a string code and predefined type-safe constants. Preserve unfamiliar and provider-specific units. Value equality, validation and serialization must be consistent across SDKs. Do not convert unfamiliar or scientifically incompatible units without a reliable conversion rule. IU conversion in particular depends on the nutrient and applicable form; mass and volume conversion requires reliable supporting information.

### 5.4.2 NutritionSet

A food may contain multiple nutrition sets, including sets with the same basis but distinct sources or preparation states. Group nutrient values by reference instead of repeating the reference on every nutrient.

| Field | Meaning |
|---|---|
| amount | Reference quantity, e.g. 100, 15, 330 |
| unit | Reference measurement unit (Unit) |
| basis | Standard amount, serving or custom reference |
| preparation | Preparation state, e.g. as sold or prepared |
| source | Source of the set, where known |
| nutrients | Dynamic nutrient collection with each nutrient's own value and unit |

A set may be associated with a Serving ID. Preserve nutrient-level source information and qualifications where available, since an upstream aggregate may combine sources. Do not mislabel unknown reference quantities or units; when reference information is incomplete, preserve the uncertainty and do not perform unsupported calculations. Distinguish source-supplied values, source-computed values, estimates and SDK-calculated values. Do not silently overwrite conflicts, merge incompatible sets, or combine as-sold and prepared data.

Support convenient per100g, per100ml and serving access, plus access to all sets and alternative sources. Default access prefers a suitable provider-recommended set where available. Preserve alternatives; exact selection rules for multiple candidates and the calculation API will be finalized in subsequent design. Allow calculation for a requested quantity only when a compatible, sufficiently defined reference exists. Do not assume mass-volume equivalence.

### Provider evidence motivating this design

The user executed live Open Food Facts API v3.6 requests on 2026-11-27 and supplied their JSON outputs in the design discussion. These observations establish the presence of multiple bases, sources and source-specific metadata; they do not establish the correctness of any individual nutrient value.

- Coca-Cola Original (5449000000996): aggregated_set was per 100 g, as sold. Input sets included packaging data per 100 g, per 100 ml and per 330 ml serving, plus estimates per 100 g. The 100 ml input included computed energy and the serving input contained a potentially inconsistent sugar value. Preserve source values and do not infer correctness from the reference alone.
- Nutella (3017620422003): aggregated_set was per 100 g, as sold. The input sets included manufacturer per 100 g (9 nutrients), manufacturer per 15 g serving (9), packaging per 100 g (12), and estimates per 100 g (61). The top-level serving_size was null despite the 15 g serving input.
- OFF's per-nutrient metadata in the observed response included source, source_index, source_per, modifier and value_computed. Source detail may occur at both set and nutrient levels.
- USDA and other providers must be mapped into the same representation without assuming that all records use a 100 g basis. Exact provider-specific rules and real-data validation belong to phase 6.

References: [OFF API schema changelog](https://openfoodfacts.github.io/openfoodfacts-server/api/ref-api-and-product-schema-change-log/), [OFF Nutrition implementation documentation](https://openfoodfacts.github.io/openfoodfacts-server/dev/ref-perl-pod/ProductOpener/Nutrition.html).

## 5.5 Servings & Measurements

A food may have multiple serving options, subject to practical memory/resource limits.

| Field | Type | Required per serving |
|---|---|---|
| id | String | Yes |
| amount | Float64 | Yes |
| unit | Unit | Yes |
| weight_g | Float64 | No |
| volume_ml | Float64 | No |
| description | String | No |

Serving IDs link related NutritionSet records to serving definitions. Use only available provider-supplied serving information, including nutrition input sets when top-level serving fields are absent. Unknown mass or volume remains null. Do not estimate missing measurements. Unit uses the open value-object approach in 5.4.1.

## 5.6 Optional Data Fields

| Group | Meaning |
|---|---|
| ingredients | Available ingredient information |
| allergens | Allergen and possible trace information |
| additives | Additives |
| media | Image URLs and available metadata |
| packaging | Packaging type, material and quantity information |
| localization | Available localized product information |

All groups are optional and individually selectable. Do not fabricate missing data, translate automatically, download images by default or interpret absent allergen information as allergen-free. Preserve source meaning. Provider projection reduces upstream data transfer only when supported.

## 5.7 Provenance & Source Attribution

| Field | Type | Required |
|---|---|---|
| provider_id | String (reuse record identity) | Yes |
| source_url | String | No |
| license | String | No |
| updated_at | DateTime | No |
| retrieved_at | DateTime | Yes |

Use UTC timestamps; preserve the original retrieval timestamp when returning cached data. Do not duplicate provider_id in storage or invent unavailable metadata. Preserve source attribution during aggregation, including set-level and nutrient-level provenance where available. License information represents applicable data terms, not the SDK license.

## 5.8 Data Profiles & Field Selection

| Profile | Standard fields |
|---|---|
| Basic (default) | Identity, name, brand |
| Nutrition | Basic + nutrition and servings |
| Product | Basic + ingredients, allergens and images |
| Full | All accessible standard fields |
| Custom | Individually selected fields and nutrients |

Use a single Food model for every profile. Maintain required identity, name and provenance even for custom projections. Allow selection of individual standard fields and nutrients. Push projection to providers where supported; otherwise filter locally. Do not promise upstream bandwidth savings when a provider does not support projection. Full does not automatically include extensions or raw_data.

## 5.9 Extensions & Raw Data

- extensions: opt-in provider-specific extra fields, namespaced to avoid collisions with shared fields.
- raw_data: opt-in original, unmodified upstream response.
- Both are disabled by default and independently configurable; Full does not enable them.
- Preserve applicable usage and license restrictions and minimize unnecessary copies and memory use.
- Exact representation of raw payloads and provider-specific extensions is to be finalized with the public API and provider mappings.

## 5.10 Serialization & Cross-language Compatibility

Use idiomatic native types while preserving common semantics.

| Concept | Rust | Dart | Python | TypeScript |
|---|---|---|---|---|
| Text | String | String | str | string |
| Float64 | f64 | double | float | number |
| Boolean | bool | bool | bool | boolean |
| List | Vec<T> | List<T> | list[T] | Array<T> |
| Optional value | Option<T> | T? | Optional[T] | Nullable/optional type |
| Unit | Unit value object | Unit value object | Unit value object | Unit value object |

Swift, Kotlin/Java and C# follow their own native type conventions with the same model semantics. The SDK exposes typed Food objects, not mandatory raw JSON parsing for consumers.

- Support JSON import/export and ISO 8601 UTC timestamps.
- Preserve missing values, explicit zero, source qualifiers, units and reference basis across language boundaries.
- Handle unknown fields in a backward-compatible manner where possible; do not assume all future fields are known.
- Avoid unnecessary JSON conversion and copying during inter-language communication.
- Preserve consistent model behavior across all seven ecosystems. Validate concrete representations in the provider, public API and compatibility test phases.

### Rust model and JSON conventions

The Rust model uses `FoodIdentity` and `Provenance` for required metadata. JSON
places them under `identity` and `provenance` and uses snake_case keys. Timestamps
serialize in UTC with a `Z` suffix. GTINs serialize as 14-digit strings. Unknown
object fields are ignored. Optional groups deserialize from either omission or
`null`. A `null` nutrient entry is treated as missing. An explicit zero or empty
collection is preserved. Serving IDs are unique within a food record so a
nutrition set can refer to one serving unambiguously.

`FoodProjection` uses the selected profile unless an explicit field set is
present. An explicit nutrient set also selects nutrition and retains reference
and source details as it filters the values. Extensions and original response
text are independent opt-ins. `raw_data` contains the original UTF-8 text as a
JSON string so that whitespace and numeric spelling survive round trips.

Nutrition selects the first compatible provider-recommended set, or the first
compatible set in provider order when no matching set is recommended. All
alternatives remain accessible. Quantity calculations preserve one set's source,
preparation and nutrient qualifiers and record that the values were calculated.
Provider-specific IDs use `provider:code`. The initial common registry and its
typed accessors are in `openfood-types`; source mapping and registry coverage are
validated alongside the providers. A synthetic [shared fixture](../tests/fixtures/common/food.json)
exercises these conventions and is available for the language compatibility suites.

## Completion

All ten phase 5 design decisions are approved. The remaining technical details explicitly deferred above include exact nutrient registry mappings, provider classification rules, set selection and conversion rules, and final host-language API signatures and serialization representations. This document does not introduce production code or claim that those mappings have already been implemented or fully validated. The next phase is 6. Provider Implementation Design.

Related documents: [Common Data Model](common-data-model.md), [Functional Requirements](functional-requirements.md), [Core Architecture Design](core-architecture-design.md), [MVP Scope](mvp-scope.md).
