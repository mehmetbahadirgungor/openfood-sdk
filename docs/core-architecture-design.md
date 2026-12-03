# OpenFood SDK — Core Architecture Design

Status: Approved, 2026-11-27. System Design & Technical Specification, phase 4. This document records design decisions, not an implemented core or finalized public API.

## 4.1 Core Architecture Pattern

Use Modular Layered Architecture with Dependency Inversion. The shared Rust core implements common behavior once, across the seven SDK ecosystems.

- Public API: idiomatic language SDK facades and binding boundaries.
- Orchestration: client, provider registry, routing and request execution pipeline.
- Domain: common models, aggregation, deduplication and ranking.
- Infrastructure: HTTP, caching, runtime and resilience.
- Provider contract: independent providers implement the common abstraction; core depends on contracts, never concrete provider implementations.

Separate responsibilities, encapsulate internal implementation details and prefer composition over inheritance. Keep domain logic platform-independent and isolate native/browser infrastructure. Avoid unnecessary abstractions and optimize resource consumption. Provider-specific mapping stays within provider implementations; shared normalization rules remain consistent across ecosystems.

## 4.2 SDK Instance & Lifecycle

Use instance-based architecture, without a mandatory global singleton. Each client owns independent configuration, registry, cache, resilience state and HTTP client by default. Shared execution infrastructure may be reused without sharing client state.

Lifecycle:

```text
Created -> Active -> Closing -> Closed
```

- Created: validate configuration; initialize resources lazily, without unnecessary network calls.
- Active: accept provider registrations and requests.
- Closing: reject new work; safely finish or cancel outstanding operations.
- Closed: release owned resources; reject reuse.

Use safe reference-counted ownership (Arc on native targets as appropriate), thread-safe state, and idempotent disposal. Retain in-flight references until operations finish or are safely cancelled. Closing one instance must not affect another. Avoid a dedicated thread pool per instance when not required. Reuse HTTP connections where supported. Browser ownership and execution must not assume native threading. Exact disposal API and cancellation policy details remain for subsequent technical design.

## 4.3 Provider Registry & Routing

Each instance has a dynamic registry of available provider objects. Consumers can register, remove, enable, disable and configure provider priority at runtime. Registration is not dynamic downloading or executing arbitrary provider code.

| Selection mode | Behavior |
|---|---|
| Single | Select only the explicitly requested provider. |
| Multiple | Select the explicitly requested providers. |
| Automatic (default) | Select eligible providers according to capabilities and routing rules. |

Do not send unsupported operations to providers. Respect explicit selection, configuration, enabled state and provider capabilities. A removed provider receives no new queries; in-flight work retains safe ownership. Do not silently switch away from an explicitly selected single provider without permission. Routing details and provider contracts are elaborated in phase 6.

## 4.4 Request Execution Pipeline

```text
Validate request
  -> Select eligible providers
  -> Look up permitted per-provider cache entries
  -> Execute necessary provider requests concurrently
  -> Normalize successful upstream responses
  -> Update permitted cache entries
  -> Aggregate / deduplicate / rank
  -> Return results and provider outcome metadata
```

The execution step applies configured timeout, retry, rate-limit, circuit-breaker, fallback and cancellation policies. Cache hits need not trigger upstream calls; cache misses use the selected provider path. Cache entries and normalized data must preserve provenance and semantics. Successful results survive other providers' failures. Distinguish an empty successful result from a failed request; expose provider outcomes and actual errors. The same pipeline serves all language SDKs.

## 4.5 Concurrency & Async Runtime

Run independent provider operations concurrently rather than serially. Use non-blocking I/O, configurable concurrency bounds and independently cancellable requests. Avoid unnecessary threads and memory consumption.

Native execution uses Tokio; browser WebAssembly uses browser-compatible asynchronous mechanisms. Do not impose native threading, Send bounds, timers or network assumptions on the browser. Maintain safe callback and in-flight ownership across language boundaries. Exact concurrency limits and runtime sizing are deferred to performance measurements and platform validation.

## 4.6 HTTP & Platform Abstraction

Use shared HTTP abstractions with target-specific implementations:

| Target | Transport |
|---|---|
| Native (Linux, Windows, macOS, Android, iOS) | Reqwest + Rustls |
| Browser | Browser Fetch API |

Use HTTPS by default, reuse connections where supported, provide shared HTTP facilities to provider implementations, and permit mock transports for deterministic tests.

Direct provider API access is the default. A consumer may configure a custom endpoint on their own backend (e.g. a compatible proxy) when CORS restrictions or credential handling require server-side access. No mandatory project-operated backend or centralized proxy. Browser CORS restrictions cannot be bypassed by Rust or WebAssembly; the consumer backend must allow the browser origin as appropriate. Confidential API credentials must not be embedded in browser code. Endpoint configuration does not imply an arbitrary backend protocol; detailed provider endpoint contracts are deferred to phase 6.

## 4.7 Error Handling & Resilience

| Mechanism | Purpose |
|---|---|
| Unified errors | Map provider failures to consistent SDK errors. |
| Timeout | Bound request waiting time. |
| Retry | Retry eligible transient failures using configurable policy. |
| Fallback | Use eligible alternative providers only when permitted. |
| Circuit breaker | Temporarily suspend requests to repeatedly failing providers. |
| Rate limiting | Respect upstream limits and rate-limit responses. |
| Cancellation | Cancel in-flight operations safely. |

Use sensible automatic defaults with consumer overrides. Permanent failures such as invalid credentials are not retried. Honor Retry-After when supplied. Keep resilience and quota state local; no mandatory centralized or cross-instance quota tracking. Return partial successful results with provider failure metadata where applicable. Bound retries and waiting; avoid needless upstream requests. Exact timeout, retry and other policy limits remain for performance testing and provider-specific constraints.

## 4.8 Caching

Default to bounded in-memory caching when permitted by provider terms. Use TTL expiration and LRU eviction.

- Configurable capacity and TTL, including provider-specific settings.
- Allow cache bypass, invalidation and complete disabling.
- Isolate cached data by instance and credential/access scope.
- Preserve valid source attribution and do not cache errors as valid food data.
- Respect provider restrictions and avoid unbounded memory consumption.

Exact defaults are deferred to measurements and provider policies. Custom cache storage (FR-035) and request coalescing (FR-036) are post-MVP, as previously approved. No mandatory persistent storage.

## 4.9 Aggregation, Deduplication & Ranking

Combine normalized provider results while preserving each record's provenance. Deduplication is configurable (enabled by default).

| Identity case | Behavior |
|---|---|
| Same provider and same external record ID | Deduplicate repeated records. |
| Different providers, same valid normalized GTIN | Group matching records if no contradictory evidence exists. |
| Similar names, different barcodes | Keep separate. |
| Similar names, no barcode | Keep separate across sources. |

Never infer identity from name, brand, quantity or semantic similarity. Do not merge or average nutrient values between providers; preserve distinct source records within GTIN groups.

Ranking strategies (conceptual names):

| Strategy | Behavior |
|---|---|
| Default | Relevance is the primary criterion; data completeness and provider priority support ordering of similarly relevant results. |
| ProviderPriority | Order by configured provider priority. |
| Relevance | Order by match to the user's query. |
| DataCompleteness | Order by completeness of available data. |
| Custom | Consumer-defined ranking algorithm. |
| None | No additional SDK ranking; preserve provider result ordering within each provider. |

Relevance may use textual matching rather than AI. Default ranking must not allow completeness alone to elevate materially less relevant foods over direct matches. Exact scoring, thresholds, weights, tie-breaking and cross-provider order when no ranking is applied are deferred to algorithm design and validation with representative provider data. Cross-language custom ranking remains a target subject to binding validation under FR-015.

## 4.10 Configuration & Observability

Zero-configuration defaults for optional settings; provider-specific required credentials and settings must still be supplied. Validate invalid or missing required settings. Allow consumer overrides.

| Setting | Default |
|---|---|
| Provider selection | Automatic |
| Ranking | Default |
| Deduplication | Enabled |
| Cache | Enabled where provider permits |
| Timeout | Automatic, sensible bounded policy |
| Retry | Automatic, eligible transient failures only |
| Language | Optional |
| Country | Optional |
| Logging | Warning |

Language and country preferences follow FR-038–041, including per-request overrides, forwarding where supported, original-language fallback and no automatic translation or extra requests by default.

Local diagnostics can report provider selection, success/failure, error reason, known provider status and cache-hit information. Log levels: Debug, Info, Warning, Error and None. Warning is the default; lower levels can be enabled by the consumer. Diagnostics require no additional provider requests. Never log API keys or sensitive data. No telemetry, centralized tracking or mandatory transmission to OpenFood. Advanced custom logging and metrics (FR-044/045) are post-MVP.

### Rust routing and transport conventions

Client close cancels active operations and waits for their owned references to
release. Cancellation of an individual provider call stays within that call.
Before starting a queued call, the client checks that the registration is still
enabled and has the expected generation. Replacing a provider therefore also
invalidates its old search continuation. A cancellation from the caller ends
the whole operation. Unrelated provider failures remain visible alongside
successful responses.

Search groups within the current page. Continuations carry only provider
cursors and their registration generations. The aggregate total is available
when deduplication is disabled and exactly one successful provider supplied an
exact total. Grouping retains separate source records, and contradictory source
identity or known manufacturer or brand evidence prevents GTIN grouping.
Custom rankers score records as exposed by the active data projection.

The native HTTP path uses Reqwest with Rustls and requires a Tokio runtime for
networking. Browser HTTP uses Fetch and streams the response with cancellation.
Both paths block automatic redirects and enforce the per-attempt response size
cap. The client initializes the transport lazily, so local custom providers can
run without initializing a network transport.

The client cache retains at most 256 responses by default with a five-minute
TTL. Retention requires provider permission, and stricter source TTLs take
precedence. Raw responses bypass caching. Cache keys include the registration,
resolved provider options, request and cursor. Invalidation blocks outstanding
cache writes that began before the clear.

The provisional provider deadline is 15 seconds, including quota waits and
retries. The retry policy allows two retries with a 200 ms initial delay and a
two-second backoff cap. A longer upstream `Retry-After` is honored within the
deadline. The circuit opens after five consecutive availability failures and
permits one probe after 30 seconds. Shared HTTP quotas count physical attempts.
GET and HEAD are retryable, and a provider can mark a POST that performs a read.
Custom providers using shared HTTP declare it in `ProviderLimits` to account
for quota at the HTTP layer. Provider quotas stay in force after client
configuration. These defaults remain subject to release benchmarks.

Local language selection uses source-supplied variants and ordered alternatives.
With original-language fallback disabled, results require a requested language.
Localization makes no extra requests. Local `tracing` diagnostics carry
provider IDs and stable error codes and omit query text, URLs, credentials and
response bodies.

## Completion and follow-up

All ten phase 4 design decisions are approved. This document does not implement production code, finalize public API signatures, establish measured performance targets or expand the approved MVP. Follow the approved functional and non-functional requirements and MVP scope. The next phase is 5. Common Data Model Specification.

Related documents: [Functional Requirements](functional-requirements.md), [Non-functional Requirements](non-functional-requirements.md), [Technology Stack](technology-stack.md), [Repository & Module Structure](repository-module-structure.md), [MVP Scope](mvp-scope.md), [Binding & Packaging PoC](binding-packaging-poc.md).
