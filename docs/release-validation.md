# OpenFood SDK v0.1.0 release validation

M12 is structured under the maintainer-approved staged release plan into **M12.1 (Public Beta Readiness → M13.1 `0.1.0-beta.1`)** and **M12.2 (Full `0.1.0` Release Readiness → M13.2 `0.1.0`)**. The [implementation ledger](../IMPLEMENTATION_STATUS.md) records the locally and externally verified work for each of the seven SDK ecosystems, and the [Beta Release Manifest](m12-beta-release-manifest.md) defines exact M12.1 verified artifacts and limitations. The [approved checklists](implementation-roadmap.md#release-readiness-checklists-m121-public-beta--m122-full-010) govern release acceptance.

## 🧪 Python shutdown correction

Production candidate `77a7600cec7d1f25d44202164699ccc48d418bbe` passed the
affected checks on Linux x86_64. The installed v0.1.0 wheels passed 6,000
shutdown subprocesses on CPython 3.10.22 and 600 on CPython 3.15.3, with
zero crashes and hangs. Each runtime passed 37 installed Python tests,
four offline consumer configurations, five provider ABI tests, compatibility
fixtures and the blocked native DNS shutdown regression. Python bridge line
coverage was 533/574 (92.86%) and host SDK statement coverage was 1265/1315
(96.20%), including both providers. Rust 1.91, Clippy, `cargo audit`,
`cargo-deny`, and the six wheel checksums, ABI tags, and notices passed.
The [implementation ledger](../IMPLEMENTATION_STATUS.md#m12-python-shutdown-correction-and-revised-candidate)
records the commands and scope. The Ubuntu 24.04 ARM64 job also passed all
37 installed Python tests on CPython 3.10.22, including the shutdown regression,
and five provider ABI tests. The run passed the full six-SDK Linux ARM64
batch, with retrieved package checksums and provenance verified. Minimum
runtime checks and the other external platforms remain open.
[ARM64 validation ledger](../IMPLEMENTATION_STATUS.md#m12-linux-arm64-external-validation-attempt-5)

## 🧪 Historical coverage and regression tests

The remaining results on this page describe production baseline
`85adc3880d69aed30459f9a8ded1c371ebcc4d6a`. The Python results above cover the
affected code on the revised candidate.

| Component | Covered / executable | Coverage | Required |
| --- | ---: | ---: | ---: |
| Rust common data model | 1093/1121 | 97.50% | 90% |
| Rust provider contract | 184/185 | 99.46% | 90% |
| Rust core engine | 2763/2845 | 97.12% | 90% |
| Rust Open Food Facts adapter | 1030/1078 | 95.55% | 85% |
| Rust USDA FoodData Central adapter | 638/650 | 98.15% | 85% |
| Rust provider wire | 491/507 | 96.84% | 80% |
| Rust native client wire | 171/189 | 90.48% | 80% |
| Rust native provider loader | 276/301 | 91.69% | 80% |
| Rust Open Food Facts native entry | 14/15 | 93.33% | 80% |
| Rust USDA native entry | 12/12 | 100% | 80% |
| Rust Dart native bridge | 539/569 | 94.73% | 80% |
| Rust browser transport | 107/116 | 92.24% | 90% |
| Rust JavaScript Wasm bridge | 263/281 | 93.59% | 80% |
| Rust Dart Wasm bridge | 77/85 | 90.59% | 80% |
| Rust browser client-wire diagnostics | 44/54 | 81.48% | 80% |
| Rust Web provider ABI | 52/60 | 86.67% | 80% |
| Rust Open Food Facts Web entry | 12/13 | 92.31% | 80% |
| Rust USDA Web entry | 8/8 | 100% | 80% |
| Rust C ABI bridge | 405/462 | 87.66% | 80% |
| Rust UniFFI bridge | 230/281 | 81.85% | 80% |
| Rust PyO3 bridge | 417/445 | 93.71% | 80% |
| Rust Node N-API bridge | 292/345 | 84.64% | 80% |
| JavaScript host, all 11 Node and browser files | 1392/1536 | 90.62% | 80% |
| Python host, CPython 3.14 statements | 1265/1315 | 96.20% | 80% |
| Swift host | 889/974 | 91.27% | 80% |
| Kotlin/JVM host | 886/1000 | 88.60% | 80% |
| C# host | 708/883 | 80.18% | 80% |
| Dart host, native and browser | 1206/1416 | 85.17% | 80% |

The Linux x86_64 and Chromium checks require coverage records for every
expected executable production file, excluding generated bindings and test
code. The coverage README records prerequisites and tool overrides.
[Coverage harnesses](../scripts/test/coverage/README.md)

```bash
python3 scripts/test/coverage/measure_rust_prod_coverage.py
bash scripts/test/coverage/measure_bridge_coverage.sh
python3 scripts/test/coverage/measure_js_coverage.py
bash scripts/test/coverage/measure_host_coverage.sh
python3 scripts/test/coverage/measure_wasm_coverage.py
python3 -m unittest discover -s scripts/test/coverage
```

The native Rust report uses `cargo llvm-cov` with separate totals for the
native provider libraries. The four foreign-harness Rust bridges run through
their language consumers. JavaScript merges Node V8 and Chromium CDP traces in
UTF-16 and counts each source line once. JVM unions executable source lines
across JaCoCo runs, and Dart combines VM counters with Chromium counters mapped
to Dart sources. Swift model and client consumers use the configured fixture
server path. Host coverage includes independent provider wrappers where shipped.

Rust Wasm uses the pinned `wasm-bindgen` and `minicov` runtime to capture LLVM
profiles from the instrumented modules as their browser fixtures execute.
The matching Rust LLVM tools map those profiles to the untransformed Wasm
binaries for the browser transport, JavaScript and Dart bridges, client wire,
and the Web provider ABI and both provider entry crates. The capture hook is
limited to the coverage build. The 13 report regressions passed. They enforce
the missing-source and below-threshold failures and cover tool selection and
line aggregation. The last adds a late Chromium helper write regression. Both
browser coverage commands passed after fixing profile and process cleanup.
The full native coverage run also passed with a relative `DART` wrapper that
recorded the real offline dependency install, analysis, and test commands.

The native coverage run passed 155 Rust tests and separately exercised all
five dynamic-library contract tests with built provider libraries. Nine
tests were skipped in the default native suite under their existing live
provider and standalone dynamic-library gates. The standalone `rust.sh`
command also passed formatting, strict Clippy, 146 tests across 42 suites,
doc-tests and the workspace build. Strict Wasm Clippy passed. The explicit
Rust 1.91 workspace all-target/all-feature and selected Wasm checks passed.

The shared offline TLS compatibility harness (`bash scripts/test/compatibility.sh`)
passed in Rust, Dart, CPython, JavaScript/Node, Swift, Kotlin/JVM and C#/.NET.
`bash scripts/test/javascript-browser.sh` passed in Chromium and Firefox.

`bash scripts/test/rust-packages.sh` verified all six Cargo archives and
passed the offline standalone consumer and independent-provider tests.

## 📈 Production performance baselines

On December 9, 2026, `bash scripts/test/release-benchmarks.sh` completed with
an explicit `PYTHON` wrapper. The wrapper was invoked twice, including for
the Python binding benchmark. All six native language bindings, V8 Wasm,
and loopback HTTPS completed. Cache churn stayed at 49,596 KiB over 2,000
requests with concurrency 8, and peak RSS was 53,948 KiB. That run overlapped
acceptance builds. The historical baseline below remains the point of
comparison for latency.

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

- A fresh `cargo audit --deny warnings` passed with serde_json 1.0.157 and
  serde, serde_core, and serde_derive 1.0.230. `cargo-deny --locked check`
  passed advisories, dependency bans,
  licenses, and sources with the existing policy. The original build-time-only
  `basic-toml` exception remains recorded in `.cargo/audit.toml` and
  `deny.toml`. The updates resolved two serde_json findings and three yanked
  serde releases found during the refresh. The final RustSec pull loaded 1,630
  advisories and passed with the corrected lockfile.
- `cargo +nightly miri test --locked -p openfood-types -p openfood-provider-native`
  passed 34 tests. The native provider tests require external libraries and ran
  separately through `bash scripts/test/provider-native.sh` (five passed).
  `OPENFOOD_FUZZ_SECONDS=15 bash scripts/test/release-fuzz.sh` completed
  92,623 executions across `common_model`, `off_parser`, `usda_parser`, and
  `wire_codec` with zero crashes.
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

The December 9, 2026 Linux v0.1.0 stage contained 33 archives and metadata files
across all seven ecosystems. `python3 scripts/package/verify-release-candidate.py
0.1.0 <stage>` checked their embedded versions and wrote `SHA256SUMS.txt`.
`sha256sum --strict --check SHA256SUMS.txt` passed all 33 entries, including the
six Cargo archives. Each Cargo archive locked serde, serde_core, and
serde_derive to 1.0.230.

`python3 scripts/test/release-candidate.py 0.1.0 <stage>` used the same stage
and rejected a missing Cargo archive, stale embedded version, and missing
third-party notice. All 24 host package archives carried the exact current
notice bytes. `bash scripts/test/third-party-notices.sh` also rejected an
inventory-only bundle and verified the three Python mirrors.

The staged archive scan checked 27 native and Wasm binaries and the portable
PDBs for the audited local source paths. `bash scripts/test/dotnet-packages.sh`
rejected invalid native format, architecture, RID, and truncated inputs.
Four packaged NuGet consumers passed, including both providers installed
independently and together. The native provider ABI fixture passed five tests
using the staged libraries. The clean CPython 3.10 consumer installed all
three staged wheels offline and passed 36 tests including the native provider
cases. The staged JVM core, OFF-only, USDA-only and combined consumer
configurations passed with the packaged native provider binaries. The SwiftPM
core and three provider configurations passed on the exact staged archives,
including five provider ABI tests against the unpacked libraries. This Arch
host supplied the existing ncurses compatibility libraries to the Swift 6.4.3
Ubuntu toolchain.

`bash scripts/test/dart-packages.sh --web` passed clean, standalone consumer
installs without Rust on the consumer path, the native AOT bundle, and the
browser fixture using packages extracted from the retained Dart archives.

The earlier multi-milestone package measurements and Flutter Android emulator
results remain in the [implementation ledger](../IMPLEMENTATION_STATUS.md).
A final provenance and checksum manifest for the full platform matrix remains
an M12 gate.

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

## ⏳ Remaining M12.2 full-release gates (deferred from M12.1 public beta; preserved in full)

M12.1 Public Beta Readiness (`0.1.0-beta.1`) prepares public visibility and transparently scoped beta release documentation without weakening any original full-`0.1.0` requirement. The [M12 external validation plan](m12-platform-validation.md) and [Beta Release Manifest](m12-beta-release-manifest.md) map every deferred full-release requirement to M12.2 hosts, post-public free standard GitHub-hosted runners, Codemagic M2 fallback, and physical-device procedures.

| Gate (M12.2 — required before M13.2 `0.1.0`) | Evidence still required |
| --- | --- |
| Platforms and devices | Complete single-candidate 39/39 multi-arch matrix (Apple ARM64/XCFramework, Intel `x86_64`, Linux ARM64, Windows `x64`/`ARM64`), `x86_64` iOS simulator, minimum-runtime Policy Items #2–#6 sign-offs, and production artifacts running on physical Android ARM64 and physical iPhone devices. |
| Package distribution | Final combined multi-platform archives across all seven ecosystems (SwiftPM, Maven/Android, NuGet, pub.dev, PyPI incl. multi-CPython ABI decision & Intel wheel tag alignment, npm, crates.io) with clean Rust-free consumer reruns and full release checksums/provenance. |
| Browser deployment | Public HTTPS live staging OFF/USDA relay CORS, CSP, COOP/COEP verification across Chromium, Firefox, desktop Safari, and physical iOS Safari under current provider requirements. |
| Performance and security | Full non-Linux performance baseline archive retrieval (Intel `x86_64` sealed upload), near-release dependency/security audit refresh, and external ODbL legal review if required before full `0.1.0`. |
| Approval | Independent final M12.2 release review against the complete 39/39 + hardware + live-staging evidence, followed by explicit maintainer readiness approval (before M13.2). |

No hosted CI minutes were consumed in this checkpoint.
