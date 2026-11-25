# Architecture B — Independent SDKs

Each implementation owns its data model, OFF/USDA parser, GTIN validation, normalization, provider registry, async HTTP calls, timeout/cancellation handling, result grouping and bounded TTL cache.

| Ecosystem | Runtime approach | HTTP/package baseline |
|---|---|---|
| Python | `asyncio` and `aiohttp` | `aiohttp==3.14.3` in an isolated wheel |
| JavaScript/TypeScript | Node `fetch`, `AbortSignal`, TypeScript declarations | Node.js 22; local npm package, no runtime dependency |
| Dart/Flutter | Dart `Future`, `HttpClient`, cancellation token | Dart SDK 3.15.0-122.0.dev; local Pub package, no runtime dependency |

Run the deterministic contracts from the repository root with:

```bash
python3 experiments/architecture-comparison/scripts/run-contracts.py b
```

TypeScript consumer declarations are checked with:

```bash
npm exec --yes --package=typescript@5.9.3 -- tsc --noEmit --strict --target ES2022 --module NodeNext --moduleResolution NodeNext experiments/architecture-comparison/architecture-b/javascript/consumer.ts
```

These are comparison prototypes, not release-ready packages. They intentionally keep the same behavior and response shape while using each ecosystem's own runtime facilities.
