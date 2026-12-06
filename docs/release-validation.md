# OpenFood SDK v0.1.0 release validation

M12 is in progress. The [implementation ledger](../IMPLEMENTATION_STATUS.md)
records the locally verified work for each of the seven SDK ecosystems. The
[approved checklist](implementation-roadmap.md#release-readiness-checklist-m12)
governs release acceptance.

## 🧪 Coverage and regression tests

| Component | Local coverage | Required | Status |
| --- | ---: | ---: | --- |
| Rust common data model (`openfood-types`) | 98.23% | 90% | Pass |
| Rust provider contract (`openfood-provider`) | 98.92% | 90% | Pass |
| Rust core engine on Linux (`openfood-core`) | 96.35% | 90% | Pass |
| Rust Open Food Facts adapter | 95.56% | 85% | Pass |
| Rust USDA FoodData Central adapter | 97.34% | 85% | Pass |
| Rust Dart FFI bridge (`openfood-dart-bridge`, excl. `frb_generated.rs`) | 94.03% | 80% | Pass |
| Rust provider wire codec (`openfood-provider-wire`) | 94.53% | 80% | Pass |
| Rust host callback/config wire (`openfood-client-wire`) | 87.87% | 80% | Pass |
| Rust native provider loader (`openfood-provider-native --include-ignored`) | 82.07% | 80% | Pass |
| Dart SDK on Linux (excl. `lib/src/generated/`) | 87.36% | 80% | Pass on measured SDK sources |
| Python SDK on Linux (CPython 3.14 statements) | 96% | 80% | Pass on measured SDK sources |
| JavaScript SDK on Linux (`openfood/dist/**/*.js`) | 89.05% | 80% | Pass on measured SDK sources |
| Swift SDK on Linux | 90.67% | 80% | Pass on measured SDK sources |
| Kotlin/JVM SDK on Linux | 85.35% | 80% | Pass on measured SDK sources |
| Shared Rust UniFFI bridge on Linux (prior M12 isolated run) | 83.50% | 80% | Recorded baseline |
| C# SDK on Linux | 85.51% | 80% | Pass on measured SDK sources |
| Rust C ABI for C# on Linux (prior M12 isolated run) | 84.94% | 80% | Recorded baseline |

These Linux x86_64 measurements exclude automatically generated bindings and
test files. `bash scripts/test/compatibility.sh` passed the shared offline
ephemeral-TLS compatibility suite across all seven ecosystems (Rust, Dart,
Python, JavaScript/Node, Swift, Kotlin/JVM, C#/.NET). Browser/WASM runtime
coverage and re-running instrumented foreign-harness cdylib coverage for
`openfood-{python,javascript,uniffi,csharp}` remain open M12 gates; the prior
isolated M12 cdylib baselines for `openfood-uniffi` (`83.50%`) and
`openfood-csharp` (`84.94%`) are preserved above.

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

## 📈 Production performance baselines

Run `bash scripts/test/release-core-benchmark.sh` for standalone core metrics or
`bash scripts/test/release-benchmarks.sh` on Linux x86_64 for the full local
baseline set (native + WASM binary sizes, multi-thread Tokio core + `Barrier`
concurrency, sustained bounded-cache churn RSS, controlled loopback HTTPS E2E,
all six native FFI bindings, and V8 JS/WASM execution). All scenarios report
p50, p95 and p99 latency in microseconds.

A local run on Linux x86_64 (`release-benchmarks.sh`) recorded 4,572 KiB
initial RSS, 52,912 KiB peak RSS, and flat sustained churn RSS (`47,152 ->
47,152 KiB` across 2,000 searches at concurrency 8 with `max_entries = 64`):

| Scenario | Concurrency | Samples | p50 (µs) | p95 (µs) | p99 (µs) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Initialization and provider registration | 1 | 512 | 0.31 | 0.44 | 0.53 |
| One uncached provider | 1 / 128 | 2,048 | 18.09 / 307.64 | 22.59 / 632.17 | 27.64 / 732.95 |
| Two uncached providers | 1 / 128 | 2,048 | 32.34 / 538.35 | 39.84 / 1,044.70 | 52.69 / 1,184.81 |
| Two providers, cache hit (`Barrier` workers) | 1 / 128 | 2,048 | 20.37 / 36.83 | 25.62 / 51.96 | 32.34 / 102.14 |
| Deduplication of 256 records | 1 / 128 | 2,048 | 705.89 / 18,837.99 | 1,103.88 / 34,987.83 | 1,169.93 / 39,195.15 |
| Expired cache fallback | 1 | 64 | 85.90 | 146.75 | 185.94 |
| Sustained bounded-cache churn | 8 | 2,000 | 122.23 | 217.63 | 261.43 |
| Loopback HTTPS E2E (`usda` search) | 1 / 8 | 128 | 777.85 / 3,623.96 | 862.15 / 6,735.11 | 902.60 / 8,326.91 |
| Loopback HTTPS E2E (`usda` lookup) | 1 / 8 | 128 | 789.58 / 3,028.69 | 1,077.65 / 4,940.68 | 1,700.86 / 5,474.65 |
| Loopback HTTPS E2E (`off` search / barcode) | 1 | 8 | 808.60 / 944.61 | 956.85 / 1,568.04 | 956.85 / 1,568.04 |

In-memory search overhead across language bindings (500 searches after warmup on Linux x86_64; JS/WASM uses 200 searches after `initializeOpenFood` at 23.38 ms init):

| Binding / Runtime | p50 (µs) | p95 (µs) | p99 (µs) | Artifact raw / gzip bytes |
| --- | ---: | ---: | ---: | ---: |
| C# C ABI (`libopenfood_csharp.so`) | 96.10 | 123.30 | 157.90 | 9,437,424 / 3,480,046 |
| Swift UniFFI (`libopenfood_uniffi.so`) | 131.46 | 144.71 | 171.55 | 9,580,792 / 3,513,047 |
| Node.js N-API (`libopenfood_javascript.so`) | 171.28 | 243.96 | 358.40 | 9,462,024 / 3,508,612 |
| JS WASM V8 (`openfood_javascript_bg.wasm`) | 182.09 | 246.37 | 393.26 | 2,634,912 / 798,631 |
| Python PyO3 (`lib_native.so`) | 330.25 | 366.15 | 405.47 | 9,942,504 / 3,573,941 |
| Dart FRB (`libopenfood_dart_bridge.so`) | 398.00 | 515.00 | 803.00 | 9,946,192 / 3,569,781 |
| Kotlin/JVM JNA (`libopenfood_uniffi.so`) | 495.94 | 801.59 | 1,191.07 | 9,580,792 / 3,513,047 |

Native provider modules measured `2,483,104` / `933,540` bytes (`libopenfood_off_native.so`) and `2,519,832` / `931,121` bytes (`libopenfood_usda_native.so`); web WASM modules measured `1,897,775` / `545,679` bytes (`openfood_off_web.wasm`), `1,893,211` / `533,090` bytes (`openfood_usda_web.wasm`), and `3,785,319` / `1,024,694` bytes (`openfood_dart_bridge.wasm`).

This run serves as a Linux x86_64 baseline. Repeat comparable runs across
target platforms before enforcing the
[performance regression policy](testing-ci-cd-design.md#85-performance-benchmarks).

## 🔐 Security and provider terms

- `cargo audit --no-fetch --deny warnings` passed with `.cargo/audit.toml`
  ignoring only build-time-only [RUSTSEC-2026-0374](https://rustsec.org/advisories/RUSTSEC-2026-0374)
  (`basic-toml` via `uniffi_bindgen`). `deny.toml` and deterministic
  `THIRD_PARTY_NOTICES.txt` bundling passed `python3 scripts/package/third-party-notices.py --check`
  across all seven ecosystems (`cargo-deny` CI check remains in the workflow).
- `cargo +nightly miri test --locked -p openfood-types` passed 29 tests, and
  `cargo +nightly miri test --locked -p openfood-provider-native` passed 3/3
  ABI tests. `bash scripts/test/release-fuzz.sh` exercised all four fuzz targets
  (`common_model`, `off_parser`, `usda_parser`, `wire_codec`) with 0 crashes.
- Gitleaks scanned local Git history with redaction enabled and reported no
  leaks. `actionlint` 1.7.12 passed all three manual-dispatch production
  workflows (`production-rust.yml`, `production-sdks.yml`, `release-candidate.yml`)
  with zero automatic triggers and zero hosted CI minutes spent.
- The review checked Open Food Facts attribution, ODbL Section 7.3.1 review
  ([security & license compliance](security-license-compliance.md#731-odbl-compliance-review)),
  database and image licensing, API identification, and rate limits. A bounded HTTPS header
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
| Platforms and devices | Full non-Linux OS, architecture and minimum-runtime matrix (Windows, macOS, iOS, Android AAR), and production Flutter artifacts running on physical Android ARM64 and iOS devices. Android emulator results and Linux packages/examples are recorded in the ledger. |
| Package distribution | Final multi-platform archives and compatibility checks, versioned SwiftPM/Maven/NuGet/pub/PyPI/npm candidate artifacts with multi-arch binaries, `cargo-deny` CI check, and release checksums/provenance. |
| Browser deployment | Safari validation, browser/WASM runtime coverage, and live staging OFF/USDA proxy CORS verification under current provider requirements. |
| Performance and security | Non-Linux performance baselines, re-running instrumented foreign-harness cdylib coverage where required, manual hosted workflow verification (within USD 0 policy), and external legal review if required before public release. |
| Approval | Independent final review against the complete production evidence, followed by explicit maintainer readiness approval (before M13). |

No hosted CI minutes were consumed in this checkpoint.
