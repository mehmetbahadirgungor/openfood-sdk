# OpenFood SDK — Common Data Model

Status: Approved conceptual model, 2026-11-24. Field names, concrete types and public API signatures remain subject to technical design.

Design principle: **Minimal by default, extensible by design.** One shared, provider-agnostic model with a small core, optional field groups, selectable data profiles and opt-in provider-specific data.

## 4.1 Food Entity
The logical groups are Identity, Description, Classification, Nutrition, Servings, Composition, Media, Localization, Provenance and Extensions. These are conceptual groups, not necessarily separate Rust structs. Avoid requiring all groups for every request.

## 4.2 Identity
| Field | Conceptual type | Required |
|---|---|---|
| provider_id | String | Yes |
| external_id | String | Yes |
| gtin | String | No |

The provider ID and external ID together identify a source record. No centrally assigned product ID. Preserve leading zeros in identifiers; normalize valid standard GTINs to 14 digits. Not all source product codes are GTINs. Support foods without barcodes. Deduplication follows FR-014: identical provider and record ID, or matching valid normalized GTIN, subject to conflict safeguards. Do not merge source nutrient values.

## 4.3 Description & Classification
| Field | Conceptual type | Required |
|---|---|---|
| name | String | Yes |
| description | String | No |
| brands | List | No |
| manufacturer | String | No |
| food_type | Enum | No |
| categories | List | No |
| tags | List | No |

### 4.3.1 Food Type
Candidate values: Generic, Branded, Prepared, Restaurant, Supplement, Other, Unknown. Use Unknown if the source type cannot be reliably determined. The list is provisional: review real provider classifications, remove unnecessary distinctions and assess overlapping types before finalizing the representation.

### 4.3.2 Categories & Tags
Preserve source categories and tags with provenance. Do not create or maintain a universal category taxonomy initially; only normalize the general food type.

## 4.4 Data Profiles & Field Selection
The consumer may choose a predefined profile or request individual fields. Conceptual profiles (names and contents provisional):
| Profile | Intended contents |
|---|---|
| Basic | Identity, name, brand |
| Nutrition | Basic fields and nutrition |
| Product | Basic fields, ingredients, allergens and images |
| Full | All accessible standard fields |
| Custom | Consumer-selected fields |

Default to the minimum necessary data. Maintain a single shared model rather than duplicating models for each profile. Core identity and provenance invariants remain available; optional groups and individual nutrients can be selected. Where supported, push field selection to the provider; otherwise filter the response locally. Do not promise bandwidth savings for providers without projection support. Preserve access to provider-specific information through opt-in extensions and raw data.

## 4.5 Nutrition Model
Use a dynamic nutrient collection, keyed by normalized nutrient identity, with value and unit rather than a permanently fixed field for every nutrient. Include only available, requested nutrients. Provide convenient, type-safe accessors for common nutrients. Missing data is absent/null, never fabricated or zero-filled. Map only scientifically equivalent nutrients and normalize compatible units.

### 4.5.1 Reference Basis
Preserve the quantity to which each nutrient value refers. Candidate bases: Per100g, Per100ml, PerServing and Custom (e.g. 150 g). A food may have multiple bases; values must be associated with their respective basis, not mixed. Do not convert mass to volume without the necessary reliable information. The exact representation of multiple bases and serving references remains a technical design decision.

## 4.6 Servings & Measurements
A food may have multiple serving options.
| Field | Conceptual example | Required per serving |
|---|---|---|
| amount | 1 | Yes |
| unit | cup | Yes |
| weight_g | 240 | No |
| volume_ml | 250 | No |
| description | One cup of milk | No |

Do not estimate serving measurements absent from the provider. Serving data is optional at the food level.

## 4.7 Optional Data
Optional selectable groups include Ingredients, Allergens, Additives, Media, Packaging and Localization. Media contains image URLs or metadata; do not download or store images by default. Image processing/storage is not the SDK's responsibility. Expose available localized data without generating translations.

## 4.8 Provenance
| Field | Description | Required |
|---|---|---|
| provider_id | Original source provider (reuse Identity field) | Yes |
| source_url | Original record URL | No |
| license | Applicable data license information | No |
| updated_at | Source record update time | No |
| retrieved_at | Time the SDK retrieved the source record | Yes |

Do not duplicate provider_id in storage merely to represent provenance. Do not invent unavailable source metadata. Preserve source attribution across normalization and aggregation.

## 4.9 Extensions & Raw Data
- extensions: provider-specific fields without a standard model counterpart.
- raw_data: original, unmodified upstream data response.
- Both are opt-in and disabled by default; Full covers standard fields, not automatic raw/extension inclusion.
- Keep access to provider-specific data without adding unnecessary fields to the shared model.
- Avoid unnecessary data copying and memory use.
- Respect applicable provider usage constraints.

## Deferred technical decisions
Finalize concrete Rust and cross-language representations, field/profile identifiers and exact defaults, nutrient identity registry, unit and basis types, food type taxonomy, projection semantics, and extension/raw response representation during technical design and provider validation.
