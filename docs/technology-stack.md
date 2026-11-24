# OpenFood SDK — Technology Stack

Status: Approved initial technology selection, 2026-11-24. Exact versions, feature flags and platform compatibility remain subject to proof-of-concept validation.

## 1.1 Core Technology Stack
| Technology | Purpose |
|---|---|
| Rust (Edition 2024) | Shared SDK core |
| Cargo | Package and dependency management |
| Tokio | Native asynchronous execution and concurrency |
| Reqwest | Shared HTTP transport |
| Rustls | Native TLS |
| Serde | Serialization and deserialization |
| serde_json | JSON processing |
| thiserror | Typed errors |
| async-trait | Async provider interfaces (candidate implementation) |
| tracing | Logging and diagnostics |
| lru | Bounded in-memory caching, with TTL policy |

Use existing libraries rather than implementing HTTP, TLS, async runtimes or JSON parsers from scratch.

## 1.2 Platform Compatibility
Separate platform-independent domain logic from platform-specific execution, timers and transport. Native targets may use Tokio, Reqwest and Rustls; browser WebAssembly targets require browser-compatible Fetch and Web APIs. Do not assume native networking, threading, Send bounds or timers are available in browsers. Validate both native and browser configurations, including provider CORS and credential constraints. The precise abstraction interfaces and dependencies are deferred to the PoC.

## 1.3 Dependency Policy
- Minimize dependencies and disable unnecessary default features.
- Isolate platform-specific dependencies.
- Prefer maintained, mature and license-compatible libraries.
- Avoid exposing implementation dependencies unnecessarily through public APIs.
- Start with a simple bounded LRU + TTL policy rather than a more complex cache.
- Choose exact supported versions, MSRV and feature flags after prototype validation.

## Next stage
Binding & Packaging Proof of Concept: validate asynchronous calls, foreign-language custom providers, selective provider packaging, lifecycle safety and distribution across the approved seven language ecosystems. No PoC results are claimed by this document.
