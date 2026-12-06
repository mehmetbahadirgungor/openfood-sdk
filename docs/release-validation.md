# OpenFood SDK v0.1.0 release validation

M12 is in progress. The [implementation ledger](../IMPLEMENTATION_STATUS.md)
records the locally verified work for each of the seven SDK ecosystems. The
[approved checklist](implementation-roadmap.md#release-readiness-checklist-m12)
governs release acceptance.

## 🧪 Coverage and regression tests

| Component | Local coverage | Required | Status |
| --- | ---: | ---: | --- |
| Rust common data model | 95.36% | 90% | Pass |
| Rust core engine | 64.24% | 90% | Open |
| Rust Open Food Facts adapter | 93.08% | 85% | Pass |
| Rust USDA FoodData Central adapter | 97.37% | 85% | Pass |
| Swift SDK on Linux | 91.27% | 80% | Pass on measured SDK sources |
| Kotlin and Java SDK on Linux | 80.46% combined, 80.36% Java facade | 80% | Pass on measured SDK sources |
| C# SDK on Linux | 82.86% | 80% | Pass on measured SDK sources |

Rust uses `cargo llvm-cov --locked -p <crate> --summary-only
--fail-under-lines <threshold>`. The LLVM summary can count multiple
instantiations of the same source lines. An earlier LCOV diagnostic counted
2,863 of 3,247 unique core lines covered (88.17%) before the latest routing
tests. The diagnostic and the LLVM gate report different metrics. Earlier
milestone measurements are retained in the ledger.

Swift uses `llvm-profdata` and `llvm-cov` with the model and typed client
consumers. The combined JVM check uses JaCoCo 0.8.14 with the Kotlin and Java
consumers. C# uses `dotnet-coverage` 18.12.0 with the typed client consumer.
These host-language measurements exclude generated bindings. They cover the
core SDK sources measured on Linux x86_64. Separate native bridge and browser
coverage remain open. The ledger preserves the previously measured Dart,
Python and Node.js coverage, along with its platform and runtime scope.

`bash scripts/test/rust.sh` passed the workspace formatting, strict Clippy,
120 tests, one doctest and debug builds. The default suite skips three live
provider checks and three dynamic library checks. `bash
scripts/test/provider-native.sh` ran the three dynamic library checks against
independently built provider binaries and passed. Typed consumers exercised
new cases for provider routing, pagination and missing data, host-created
models, structured errors and exact numeric values.

`bash scripts/test/rust-packages.sh` verified all six Cargo packages and
passed offline standalone consumer and independent-provider tests. The
package check now isolates its Cargo target directory so previous versions
of an unpacked sibling crate cannot contaminate verification.

## 📈 Production Rust benchmark

Run `bash scripts/test/release-core-benchmark.sh` on a comparable host. The
release benchmark runs on a single-thread Tokio runtime with asynchronous,
in-memory fixtures. It measures 512 initialization samples, 2,048 searches
per provider/count scenario after 64 warm-ups, and 64 expired-cache searches.
It verifies cache traffic against the fixture counters and checks that the
large scenario groups 256 source records into 128 two-source groups. It
reports p50, p95 and p99 request latency in microseconds. Wall-clock sample
throughput includes initialization teardown and the deliberate TTL delay in
their respective scenarios. Linux reports initial and peak resident memory.

One local run on Linux x86_64 (Ryzen 5 5600H) recorded 3,644 KiB initial
RSS and 19,300 KiB peak RSS. It used 12.97 seconds of user CPU and 1.80
seconds of kernel CPU in 15.06 seconds elapsed. Selected latency results
are in microseconds.

| Scenario | Concurrent requests | p50 | p95 | p99 |
| --- | ---: | ---: | ---: | ---: |
| Initialization and provider registration | 1 | 4.75 | 5.24 | 5.73 |
| One uncached provider | 1 | 28.84 | 35.76 | 42.53 |
| Two uncached providers | 128 | 4,026.41 | 4,831.75 | 5,082.13 |
| Two providers, cache hit | 128 | 24.86 | 29.19 | 37.30 |
| Deduplication of 256 records | 128 | 91,211.76 | 225,296.30 | 287,308.92 |
| Expired cache fallback | 1 | 148.34 | 208.27 | 268.05 |

This run serves as a local baseline. Repeat comparable runs before applying
the [performance regression policy](testing-ci-cd-design.md#85-performance-benchmarks).

## 🔐 Security and provider terms

- `cargo audit` reported no known vulnerable workspace dependencies and one
  unmaintained dependency in the optional UniFFI binding-generation chain.
  [RUSTSEC-2026-0374](https://rustsec.org/advisories/RUSTSEC-2026-0374)
- `cargo +nightly miri test --locked -p openfood-types` passed 29 tests.
  `bash scripts/test/release-fuzz.sh` completed 414,920 sanitized common-model
  parser inputs in 26 seconds without a crash. It exercises GTIN, units,
  food, nutrition and query deserialization. Provider parser and full FFI
  security coverage remain open.
- Gitleaks scanned local Git history with redaction enabled and reported no
  leaks. `actionlint` 1.7.12 passed both workflows. Hosted logs and final
  artifact provenance remain part of release acceptance.
- The review checked Open Food Facts attribution, database and image
  licensing, API identification, and rate limits. A bounded HTTPS header
  check returned HTTP 200 for the product CORS request and search preflight.
  Live browser verification remains open. The current API guide calls for
  staging during application tests and asks for a custom User-Agent. The SDK's
  direct browser path uses the browser-managed User-Agent. A staging or
  consumer-managed endpoint needs verification for that deployment.
  [Open Food Facts API guide](https://openfoodfacts.github.io/documentation/docs/Product-Opener/api/)
  [Open Food Facts terms](https://world.openfoodfacts.org/terms-of-use)
- USDA FoodData Central data is released under CC0 1.0. Keep its API key
  scoped to the server. The browser SDK has a consumer-managed HTTPS proxy
  path and passed fixture validation. The release deployment remains open.
  [USDA API guide](https://fdc.nal.usda.gov/api-guide/)

## 📦 Remaining release gates

| Gate | Evidence still required |
| --- | --- |
| Platforms and devices | Full supported OS, architecture and minimum-runtime matrix, Windows and Apple packaged installs, and production Flutter artifacts running on physical Android ARM64 and iOS. Android emulator results and Linux SwiftPM checks are recorded in the ledger. |
| Package distribution | Final multi-platform archives and compatibility checks, including combined Maven and NuGet artifacts, versioned SwiftPM dependency resolution, checksums and provenance for the candidate to be released. |
| Browser deployment | Supported browser matrix and coverage, and real OFF and USDA endpoint paths under current provider requirements. |
| Performance and security | Controlled HTTP end-to-end, WASM and per-language FFI baselines, repeatable regression comparisons, package size, broader parser and FFI security validation, and review of relevant hosted logs. |
| Approval | Independent final review against the complete production evidence, followed by explicit maintainer readiness approval. |

No hosted CI minutes were consumed in this checkpoint.
