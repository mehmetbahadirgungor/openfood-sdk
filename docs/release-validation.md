# OpenFood SDK v0.1.0 release validation

M12 is in progress. The [implementation ledger](../IMPLEMENTATION_STATUS.md)
records the locally verified work for each of the seven SDK ecosystems. The
[approved checklist](implementation-roadmap.md#release-readiness-checklist-m12)
governs release acceptance.

## 🧪 Coverage and regression tests

| Component | Local coverage | Required | Status |
| --- | ---: | ---: | --- |
| Rust common data model | 95.36% | 90% | Pass |
| Rust core engine on Linux | 96.96% | 90% | Pass |
| Rust Open Food Facts adapter | 93.08% | 85% | Pass |
| Rust USDA FoodData Central adapter | 97.37% | 85% | Pass |
| Swift SDK on Linux | 91.27% | 80% | Pass on measured SDK sources |
| Kotlin and Java SDK on Linux | 80.46% combined, 80.36% Java facade | 80% | Pass on measured SDK sources |
| Shared Rust UniFFI bridge on Linux | 83.50% | 80% | Pass across Swift, Kotlin and Java consumers |
| C# SDK on Linux | 82.86% | 80% | Pass on measured SDK sources |
| Rust C ABI for C# on Linux | 84.94% | 80% | Pass on measured bridge sources |

Rust uses `cargo llvm-cov --locked -p <crate> --summary-only
--fail-under-lines <threshold>` with a fresh `CARGO_TARGET_DIR` per measurement.
The initial shared coverage directory yielded 64.24% for core, and its
LCOV export yielded 88.94% using distinct source lines. The fresh directory
reported 96.96% for the same Linux tests and 3,162 counted lines instead of
4,773. It passed the original gate with the same compiler and test command.

Swift uses `llvm-profdata` and `llvm-cov` with the model and typed client
consumers. The combined JVM check uses JaCoCo 0.8.14 with the Kotlin and Java
consumers. C# uses `dotnet-coverage` 18.12.0 with the typed client consumer.
These host-language measurements exclude generated bindings. They cover the
core SDK sources measured on Linux x86_64. The typed C# client also passed
against an instrumented Rust C ABI from `cargo llvm-cov show-env --sh` and
`cargo build --locked -p openfood-csharp`. `cargo llvm-cov report
-p openfood-csharp --summary-only --fail-under-lines 80` passed. The Kotlin and
Java consumers reached 80.13% of the instrumented shared Rust UniFFI bridge.
The Swift consumer passed with the instrumented bridge preloaded and the
combined `cargo llvm-cov report -p openfood-uniffi --summary-only
--fail-under-lines 80` passed at 83.50%. The ledger preserves the previous
Dart, Python and Node.js measurements. Browser coverage remains open.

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

## 📦 Local package integrity

Set `OPENFOOD_VERIFIED_ARCHIVES` to an output directory when running
`scripts/test/dart-packages.sh`, `scripts/test/javascript-browser.sh` or
`scripts/test/python.sh`. These checks retain the exact archives from the
consumer installations after validation succeeds. Use a fresh output
directory for each platform and configuration. The package smoke tests use
fixtures and offline or loopback installs.

The local set includes Rust crates, the three Linux and Web Dart packages,
CPython 3.10 and 3.14 core wheels and separate provider wheels, Node and
Web npm packages, Linux SwiftPM archives, Linux JVM and Android AAR packages,
and Linux NuGet packages. The ignored local artifact directory records 35
archive and metadata SHA-256 hashes, including the Flutter APK, and 34
embedded native library and WASM hashes.
From that directory on Linux, generate and verify the archive manifest with
the following commands.

```sh
find . -type f ! -name SHA256SUMS ! -name NATIVE-SHA256SUMS -print0 |
    LC_ALL=C sort -z | xargs -0 sha256sum > SHA256SUMS
sha256sum --strict --check SHA256SUMS
```

The manifest records verified local builds across milestones. The release
needs a manifest for the final full matrix.

The Dart archive rerun with `--flutter` compiled the standalone Flutter Linux
and Web releases and passed four Flutter tests. The local manifest retains
the three SDK and provider archives from that run. A subsequent `--web` run
verified that the export copies only these three SDK packages. The Dart and JavaScript Web checks
passed on Chromium 158 and Firefox 161. The Python recheck passed 31
installed tests on each CPython version, independent and combined provider
installs on 3.14, and the exact wheel provider libraries against the Rust
contract fixture.

## 📱 Standalone Flutter on Android ARM64

`bash scripts/test/flutter-android-release.sh <NDK tools> <output>` built
the ARM64 APK from the standalone pantry app and production Rust bridge using
Flutter 3.50.0-0.3.pre, NDK 28.2.13676358, Gradle 9.5 and Android build tools
36.0.0. The script verified the APK signature, 16 KiB ZIP placement, and the
packaged bridge against the NDK-stripped build output. The three packaged ELF
libraries independently passed 16 KiB load-segment alignment checks.

The x86_64 Android API 36 emulator selected `primaryCpuAbi=arm64-v8a` using
ARM64 translation and ran with 4 KiB runtime pages. The installed APK matched
the local SHA-256 `cccc5a41857fc2da482d4ed5e3e270823fb3dc9e0fb4434f02f4badaa037455d`.
The app opened, returned Rolled oats from search, displayed Steel-cut oats on
the next page, and found Rolled oats by record ID. The [example guide](../examples/flutter/README.md#build-and-run-on-android-arm64)
records the physical test procedure. Physical Android ARM64 and iOS runs
remain open.

## ⏳ Remaining release gates

| Gate | Evidence still required |
| --- | --- |
| Platforms and devices | Full supported OS, architecture and minimum-runtime matrix, Windows and Apple packaged installs, and production Flutter artifacts running on physical Android ARM64 and iOS. Android emulator results and Linux SwiftPM checks are recorded in the ledger. |
| Package distribution | Final multi-platform archives and compatibility checks, including combined Maven and NuGet artifacts, versioned SwiftPM dependency resolution, checksums and provenance for the candidate to be released. |
| Browser deployment | Supported browser matrix and coverage, and real OFF and USDA endpoint paths under current provider requirements. |
| Performance and security | Controlled HTTP end-to-end, WASM and per-language FFI baselines, repeatable regression comparisons, package size, broader parser and FFI security validation, and review of relevant hosted logs. |
| Approval | Independent final review against the complete production evidence, followed by explicit maintainer readiness approval. |

No hosted CI minutes were consumed in this checkpoint.
