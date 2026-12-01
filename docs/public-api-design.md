# OpenFood SDK — Public API Design

Status: Approved — System Design & Technical Specification, phase 7. This document records all ten approved public API design decisions. It supplements the [core architecture](core-architecture-design.md), [common data model](common-data-model-specification.md) and [provider implementation design](provider-implementation-design.md). Dart examples illustrate the intended API; they are not production code or a claim that generated bindings already expose these exact signatures.

## 7.1 Client Initialization & Lifecycle

```dart
final client = OpenFoodClient(
  providers: [
    OpenFoodFactsProvider(),
    USDAProvider(apiKey: 'API_KEY'),
  ],
);

await client.close();
```

- Use independent client instances, not a mandatory singleton.
- Accept provider registration at construction or afterward. Only installed provider packages are available; credentials remain consumer-supplied where required.
- Validate configuration and initialize resources lazily; construction does not perform unnecessary network requests.
- Follow Created → Active → Closing → Closed lifecycle. Closing rejects new work, safely finishes or cancels outstanding work and releases owned resources. Repeated close is safe.
- One client's lifecycle does not affect another client. Preserve in-flight ownership as described in phase 4.
- Use idiomatic lifecycle equivalents in other languages; exact close/cancel policy and language-specific signatures require implementation validation.

## 7.2 Provider Management API

| Dart API | Purpose |
|---|---|
| registerProvider(provider) | Register an existing provider |
| removeProvider(id) | Remove a provider |
| enableProvider(id) | Enable a registered provider |
| disableProvider(id) | Disable without removing configuration |
| getProvider(id) | Access a registered provider |
| setProviderPriority(id, priority) | Update provider priority |
| providers | List registered providers |

```dart
client.registerProvider(USDAProvider(apiKey: 'API_KEY'));
client.disableProvider('usda');
client.enableProvider('usda');
client.setProviderPriority('usda', 10);
client.removeProvider('usda');
```

Reject duplicate provider IDs in the same registry. Higher numeric priority means higher priority. Expose capabilities and known status. Removed or disabled providers receive no new requests; retained in-flight calls must be handled safely according to the approved lifecycle. All registry changes are instance-scoped. Final missing-ID behavior, return types, asynchronous management signatures and status representations remain implementation details.

## 7.3 Search & Lookup API

| Method | Purpose | Result |
|---|---|---|
| search(query) | Text search | SearchResult |
| getByBarcode(barcode) | Barcode lookup | LookupResult |
| getById(id, provider: ...) | Provider-specific record lookup | LookupResult |
| getBatch(ids, provider: ...) | Batch record lookup | BatchResult |

```dart
final search = await client.search('chicken breast');
final barcode = await client.getByBarcode('3017620422003');
final item = await client.getById('171077', provider: 'usda');
final batch = await client.getBatch(
  ['171077', '171078', '171079'],
  provider: 'usda',
);
```

All retrieval operations are asynchronous. Default routing selects eligible providers automatically; callers can explicitly select one or multiple providers for applicable operations. A provider-specific external ID must always have provider identity, including the illustrated batch of IDs belonging to one provider. Cross-provider batch representation remains to be specified. Accept barcodes as strings and preserve leading zeros; GTIN normalization follows phase 5. Return the common model and preserve successful outcomes across provider failures. Do not silently override explicit single-provider selection.

## 7.4 Query Options & Data Profiles

Use a typed QueryOptions object with optional parameters rather than an ever-growing list of individual method arguments.

| Option | Purpose |
|---|---|
| providers | Explicit provider selection; omitted means configured/default selection |
| profile | DataProfile selection; default Basic |
| fields | Selected standard fields |
| nutrients | Selected nutrient identities |
| pageSize | Requested page size; default 20 |
| language | Preferred language |
| country | Preferred country |
| filters | Supported search filters |
| ranking | Ranking strategy |
| deduplicate | Deduplication/grouping setting |
| bypassCache | Bypass the cache for this request |

```dart
await client.search('chicken', options: QueryOptions(
  profile: DataProfile.nutrition,
  providers: ['usda'],
  pageSize: 30,
));

await client.search('chicken', options: QueryOptions(
  profile: DataProfile.custom,
  nutrients: [Nutrient.protein, Nutrient.energyKcal],
));
```

Profiles follow phase 5: Basic, Nutrition, Product, Full and Custom. Required identity, name and provenance remain present. Extensions and raw data are independently opt-in, even for Full. Validate conflicting or invalid options and apply per-request overrides above configured defaults without overriding mandatory provider restrictions. Do not pretend unsupported filters, projection or localization are supported. Only expose upstream bandwidth savings where the provider supports projection. Options apply only to relevant operations; exact filter types, profile/field interactions, provider-selector syntax and opt-in representation are not finalized.

## 7.5 Result & Pagination API

Use typed results rather than returning only unannotated food lists.

### SearchResult

| Field / method | Meaning |
|---|---|
| items | Retrieved food results |
| totalCount | Known total count; null if unknown |
| hasNextPage | Whether another page is available |
| providerResults | Provider-level outcome metadata |
| isPartial | Whether the result is partially successful |
| nextPage() | Retrieve a subsequent page on demand |

```dart
final result = await client.search('chicken');

for (final food in result.items) {
  print(food.name);
}

if (result.hasNextPage) {
  final next = await result.nextPage();
}
```

Maintain each provider's pagination state internally. Do not load all pages automatically. Do not present a sum of upstream counts as an exact deduplicated total unless that interpretation is valid. Preserve provider provenance and grouped source records according to phase 4.

### LookupResult and BatchResult

LookupResult supports multiple source records, including multiple providers matching a barcode. BatchResult exposes individual requested record outcomes, including failures, while preserving successful records. Distinguish a successful empty lookup from an unsuccessful request. Preserve partial results and provider error metadata. Exact result item/group types, aggregate-count semantics, exhaustion behavior, next-page lifetime, cross-page deduplication, batch ordering and per-item status fields require explicit implementation contracts and tests; this design does not establish those details.

## 7.6 Food & Nutrition API

```dart
food.name
food.brands
food.gtin
food.ingredients
food.allergens
food.servings
food.provenance

food.nutrition?.per100g?.protein
food.nutrition?.per100g?.energyKcal
food.nutrition?.per100ml?.sugars
food.nutrition?.per100g?.get('nutrient_id')

final nutrition = food.nutrition?.calculate(
  amount: 250,
  unit: Unit.gram,
);
print(nutrition?.protein);
```

- Use immutable exposed data models and typed accessors for every standardized registry nutrient, not only macros. Keep dynamic access to provider-specific/new nutrient identities.
- Missing data remains absent/null, distinct from zero. Expose alternative nutrition sets, sources and servings. Convenient getters do not replace provenance, nutrient units or source qualification.
- Calculate quantity-specific values only where a compatible reference is available. Preserve calculated-versus-reported distinctions. Do not convert mass to volume without reliable supporting information; do not merge inconsistent sources or preparation states.
- Support JSON import/export with shared semantics and UTC timestamps, as defined in phase 5.
- Use the approved extensible immutable Unit value object, e.g. Unit.gram, Unit.milligram, Unit.milliliter, Unit.kilocalorie, Unit('slice'), Unit('scoop'). Never force custom units into a closed enum.
- Exact getter value types (including numeric access versus metadata), reference selection rules, calculation outcomes, complete registry and JSON representation require implementation validation.

## 7.7 Error Handling & Cancellation

Common conceptual error categories:

| Error | Meaning |
|---|---|
| NetworkError | Network communication failure |
| TimeoutError | Deadline exceeded |
| RateLimitError | Upstream rate limit |
| AuthenticationError | Invalid or missing credentials as applicable |
| ProviderUnavailableError | Provider unavailable, e.g. HTTP 503 |
| UnsupportedOperationError | Unsupported operation |
| InvalidRequestError | Invalid request |
| ParseError | Response cannot be parsed |
| CancelledError | Request cancelled |
| ClientClosedError | Client no longer accepts work |

```dart
final token = CancellationToken();
final future = client.search('chicken', cancellationToken: token);
token.cancel();
```

Provide consistent stable error meanings/codes across languages using idiomatic host-language error handling. Preserve sanitized underlying error details without exposing credentials. Retry only eligible transient failures within policy and honor Retry-After; do not retry cancellation or permanent failures. Successful outcomes survive other provider failures. A successful not-found result is not an error. Custom provider exceptions must be captured at the callback boundary and converted safely.

Cancellation prevents unnecessary outstanding work where supported and must not create unsafe FFI lifetimes or retry cancelled operations. Exact numeric/string codes, exceptions-versus-result boundaries (including all-provider failure), cancellation behavior for partial results and non-cooperative custom providers are still to be defined and tested.

## 7.8 Configuration & Customization

| Setting | Default |
|---|---|
| Provider selection | Automatic |
| Profile | Basic |
| Page size | 20 |
| Ranking | Default |
| Deduplication | Enabled |
| Cache | Enabled if permitted |
| Timeout | Automatic bounded policy |
| Retry | Automatic eligible failures only |
| Rate limiting | Provider limits |
| Language/country | Unspecified |
| Logging | Warning |

```dart
final client = OpenFoodClient(
  providers: [OpenFoodFactsProvider()],
  config: OpenFoodConfig(
    cache: CacheConfig(
      maxEntries: 500,
      ttl: Duration(minutes: 30),
    ),
    timeout: Duration(seconds: 10),
    retry: RetryConfig(maxRetries: 2),
    language: 'tr',
    country: 'TR',
    logLevel: LogLevel.warning,
  ),
);
```

The numeric values in this example are illustrative consumer overrides, not approved default values.

For overlapping configurable options, priority is request override > provider configuration > client configuration > SDK defaults. Mandatory provider restrictions and applicable security constraints always apply. Not every option exists at every level. Validate settings, expose typed configuration, isolate client state, and allow cache and logging to be disabled. Provide custom ranking following FR-015, subject to cross-language callback validation. Do not add telemetry. Post-MVP custom cache storage, coalescing and advanced metrics/logging remain deferred.

## 7.9 Language-specific API Design

All seven SDK ecosystems expose equivalent core functionality with idiomatic naming, native types and asynchronous conventions.

| Ecosystem | Example operation | Async convention | Approved binding path |
|---|---|---|---|
| Rust | get_by_barcode() | Future | Native Rust |
| Dart / Flutter | getByBarcode() | Future | Flutter Rust Bridge |
| Python | get_by_barcode() | Coroutine | PyO3 |
| JavaScript / TypeScript | getByBarcode() | Promise | NAPI-RS (Node), wasm-bindgen (browser) |
| Swift | getByBarcode() | async/await | UniFFI |
| Kotlin / Java | getByBarcode() | suspend / CompletableFuture | UniFFI plus language adaptation as needed |
| C# | GetByBarcodeAsync() | Task | C ABI / P/Invoke |

Use native model types, typed IDE completion and host-language error conventions. Keep common business logic in Rust rather than reimplementing it per language. Hide generated binding internals behind idiomatic public APIs. Consumers of non-Rust SDK packages must not need a Rust toolchain for supported prebuilt targets. Document platform-specific restrictions, browser CORS and credential handling. Preserve independently installable providers and custom-provider support in every ecosystem. Method names above are intended conventions, not fully verified per-language signatures. Final signatures, provider callback contracts and platform compatibility require implementation and compatibility tests.

## 7.10 API Versioning & Compatibility

Follow [Semantic Versioning 2.0.0](https://semver.org/) across the seven ecosystems.

| Version component | Purpose after stable 1.0.0 |
|---|---|
| MAJOR | Backward-incompatible public API changes |
| MINOR | Backward-compatible new functionality and API deprecations |
| PATCH | Backward-compatible bug fixes |

0.x versions are initial development; 1.0.0 defines the first stable public API. Do not imply stability guarantees during 0.x development. This is a versioning policy, not a new public release schedule or change to the approved private-until-MVP policy.

- Independently update provider packages while maintaining compatible core contracts.
- Validate package/contract compatibility and report incompatible combinations clearly rather than invoking unsafe native interfaces.
- Deprecate APIs before removal; document breaking changes and provide migration guides.
- Maintain backward-compatible JSON/data-model and binding semantics within the applicable stable API contract.
- Update CHANGELOG.md for releases. Follow SemVer's immutable published-version rule.
- Exact package dependency ranges, ABI version/compatibility checks, schema versioning representation and release coordination are implementation deliverables. A common versioning policy does not require lockstep version numbers for all independent packages.

## Completion and remaining technical contracts

All ten phase 7 decisions are approved at the public API design level. No production code, binding generation, CI change or package publication is included. The examples establish intended usage, not an exhaustive API reference. Before release, specify and validate exact method signatures and types in all seven ecosystems, the custom FoodProvider contract and native/browser async boundaries, pagination and batch outcome semantics, error and cancellation contracts, full nutrient registry/calculation behavior, JSON schema compatibility, and package/ABI checks. Retain phase 6's outstanding OFF and USDA validation items; do not treat an unverified upstream behavior as implemented.

The next phase is 8. Testing & CI/CD Design, based on the approved [testing and distribution requirements](testing-distribution.md) and [binding PoC report](binding-packaging-poc.md).
