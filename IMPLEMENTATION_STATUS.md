# OpenFood SDK v0.1.0 implementation status

Branch `implementation/mvp`, based on `cf3e356`. Scope is M01–M12 of the
[approved roadmap](docs/implementation-roadmap.md).

| Milestone | Implementation | Validation |
|---|---|---|
| M01 Project Foundation | Workspace and initial development infrastructure complete | Linux local checks passed. Hosted smoke run pending a platform-specific need. |
| M02 Common Data Model | Shared Rust model and typed requests/results complete | Linux tests, coverage, audit and WASM compile passed. Provider mapping and language parity remain open. |
| M03 Core Engine | Provider contract, lifecycle, routing, HTTPS, cache, resilience and localization implemented | Linux tests, Android ARM64 compile, WASM compile/lint and Chromium Fetch fixture passed. Real browser endpoints and release benchmarks remain open. |
| M04 Official Providers | Independent OFF and USDA adapters implemented | Offline contracts, live native reads, WASM compile/lint and local crate packaging passed. Browser provider deployment remains open. |
| M05 Rust SDK | Public Rust facade and standalone example implemented | Linux x86_64 and WASM compile checks passed. Published registry and full platform validation remain M12 gates. |
| M06 Dart and Flutter | Production bridge, independent packages and standalone example implemented | Dart VM, AOT and Flutter passed on Linux x86_64. Dart Web and Flutter Web passed in Chromium and Firefox. Android ARM64 libraries linked. The full release matrix is open. |
| M07 Python | Production PyO3 SDK, typed policies and ranking, and independent provider wheels implemented | Local roadmap acceptance passed on CPython 3.10.22 and 3.14, Linux x86_64. The production release matrix remains open. |
| M08 JavaScript and TypeScript | Node.js and direct browser SDKs, typed policies, and independent OFF and USDA packages implemented | Local roadmap acceptance passed on Linux x86_64, Chromium and Firefox. The release matrix remains open. |
| M09 Swift | Production UniFFI SDK and independent SwiftPM packages implemented. | Local SwiftPM and native integration passed on Linux x86_64. Apple XCFramework, simulator, physical device and release measurements are open. |
| M10 Kotlin and Java | Production Kotlin and Java SDK, separate Maven packages and Android AARs implemented. | Linux x86_64 JVM and Android API 36 x86_64 and translated ARM64 passed. Physical Android ARM64, minimum API and the release matrix are open. |
| M11 C# | Production C ABI SDK and independent NuGet packages implemented. | Local NuGet, .NET 10 and native integration passed on Linux x86_64. The production release matrix remains open. |
| M12 Release Readiness | **M12.1 (`M13.1` `v0.1.0-beta.1`), M12.2 & M13.2 (`v0.1.0`) CLOSED (2026-12-23/24)** | **All 7/7 ecosystems published & clean-room verified live at `0.1.0`** (`crates.io`, `PyPI` 41/41 wheels, `npm` with Sigstore provenance, `pub.dev`, `NuGet.org`, `Maven Central` `io.github.mehmetbahadirgungor`, `SwiftPM` B2 remote repos + GitHub Release `v0.1.0` `94/94` assets) on invariant candidate `b75a98ca` at USD 0.00. All bootstrap tokens revoked; OIDC Trusted Publishing migrated (`docs/m13-2-publication-plan.md`). Physical Android ARM64 & physical iOS native Release remain tracked for `v0.1.x`. |

## M01 checkpoints

- M01-T01, `4a33935` — Preserved the Edition 2024 Cargo workspace and existing
  `openfood-types` member. Experiments remain excluded.
- [M01-T02](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/1),
  `Set up local Rust verification and manual CI` — Added the pinned Rust 1.96.0
  toolchain, a reusable local validation script, a manual-only Linux job,
  developer instructions and the approved dual license texts. No empty crates
  were added. Acceptance covers the foundation portions of NFR-023–028.
  `bash -n scripts/test/rust.sh`, `bash scripts/test/rust.sh`, `actionlint
  .github/workflows/production-rust.yml` (v1.7.7), and `git diff --check` passed
  locally. The starting crate has no executable model code or tests to measure
  for coverage and no external dependencies to audit.

## M02 checkpoint

`Implement the shared food, nutrition and request models` covers
[M02-T01](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/2) and
[M02-T02](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/3).
The acceptance slice covers FR-007–012 and NFR-008–013 for the shared model and
the typed shapes needed for retrieval, partial results and localization.
The contract validates GTINs and serving IDs, uses one dynamic nutrient
collection with typed registry getters, and preserves bases, explicit zero,
qualifiers and provenance. JSON import treats null nutrients as missing and
keeps Float64 precision. Independent review led to regression tests for both
cases and ambiguous serving references. Core search and provider integration
remain separate acceptance gates.

- `bash scripts/test/rust.sh` passed with 29 tests on Linux x86_64.
- `cargo llvm-cov --locked -p openfood-types --summary-only --fail-under-lines 90`
  passed with 99.34% reported line coverage.
- `cargo check --locked -p openfood-types --target wasm32-unknown-unknown` and
  `cargo audit --no-fetch --deny warnings` passed. WASM runtime execution is
  pending browser SDK validation.
- `cargo package --locked -p openfood-types --allow-dirty` built the local
  crate archive. The shared-fixture integration test runs from the repository
  and is excluded from the archive. Registry metadata and release packaging
  remain M12 work.

## M03 checkpoints

- [M03-T01](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/4),
  `Define async provider and HTTPS transport contracts` — Contract portions
  of FR-001–006, FR-018–025, FR-030 and NFR-009–010/NFR-023–028. The new
  provider crate supports dynamic custom providers, thread-safe native
  futures, local browser futures, capability reporting and cancellation.
  Independent review confirmed platform bounds and identified two contract
  fixes. Barcode verification preserves partial matches, and the transport
  contract disables automatic redirects. The workspace suite passed 35 tests,
  including 6 provider tests. `cargo check --locked -p openfood-provider
  --target wasm32-unknown-unknown --all-targets`, `cargo llvm-cov --locked -p
  openfood-provider --summary-only` (98.82% reported line coverage) and
  `cargo audit --no-fetch --deny warnings` passed. The contract defines bounds
  and cancellation expectations. Actual I/O enforcement is M03-T03 work.
- [M03-T02](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/5) and
  the transport portion of [M03-T03](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/6),
  `Implement core routing, lifecycle, and secure HTTPS transports` — Registered
  providers are isolated per client. Bounded asynchronous routing preserves
  provider outcomes, record identity, grouping, per-provider pagination and
  batch ordering. Independent review led to fixes for cancellation isolation,
  queued requests against removed registrations, malformed batch responses and
  invalid source identities. Actual HTTPS I/O now uses Reqwest/Rustls on native
  and streaming Fetch on browser targets. The workspace suite passed 56 tests,
  including 21 core tests and loopback TLS checks. `cargo llvm-cov --locked -p
  openfood-core --summary-only` reported 94.41% line coverage on native code.
  `cargo check` and Clippy passed with `--target wasm32-unknown-unknown --all-targets`.
  `cargo audit --no-fetch --deny warnings` passed with webpki-roots 1.0.12
  after resolving RustSec RUSTSEC-2026-0381. Fetch runtime behavior remains
  unverified. The local browser harness needs the matching wasm-bindgen CLI.
- [M03-T03](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/6),
  `Add provider cache, resilience and localization policies` — Implements
  FR-026–027, FR-029–034, FR-037–043 and FR-046–049 where applicable to the core;
  configurable provider fallback (`FR-028`) was omitted from the original M03-T03
  implementation and was subsequently implemented and verified across the Rust
  core and all six host SDKs during M12 audit remediation (`4863953`, `1affdb0`,
  `2283459`, `e237bbd`, `03de740`, `a9f6921`, `cacad43`). Tested
  cache invalidation and batch reuse, source TTLs, raw bypass, bounded retries,
  deadlines, per-attempt quotas, circuit probes and local source-language
  selection. `bash scripts/test/rust.sh` passed 76 tests. `cargo llvm-cov
  --locked -p openfood-core --summary-only --fail-under-lines 90` passed with
  95.85% reported line coverage. Workspace WASM compile and Clippy, core
  Android ARM64 compile with NDK r28c, and `cargo audit --deny warnings`
  passed. Fetch runtime, full platform testing and performance evidence remain
  open. The cache and resilience primitives received focused subagent work.
  Final integration was self-reviewed after reviewer slots hit usage limits.
  Checkpoints from this point are local commits under the maintainer's updated
  instructions.
- `Exercise the browser Fetch transport in Chromium` — Chromium and
  ChromeDriver `158.0.8127.88` ran the production Fetch transport against a
  deterministic browser-local mock. The test checked Fetch request policy,
  streamed chunks, body limits, cancellation, abort on drop, blocked redirects
  and sanitized failures. `CHROMEDRIVER=/usr/bin/chromedriver
  CARGO_TARGET_WASM32_UNKNOWN_UNKNOWN_RUNNER=wasm-bindgen-test-runner cargo test
  --locked -p openfood-core --target wasm32-unknown-unknown --lib
  browser_fetch_streaming_and_abort` passed using wasm-bindgen CLI `0.2.130`
  on `PATH` or its absolute runner path. Native workspace checks, WASM
  Clippy and RustSec audit passed. Real CORS, provider behavior and other
  production browsers remain M08/M12 gates.

## M04 checkpoint

`Implement the Open Food Facts and USDA provider adapters` covers
[M04-T01](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/7) and
[M04-T02](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/8).
It addresses FR-001–012, FR-020–021, FR-031 and NFR-012/NFR-014–018/NFR-024
for the official sources. Both crates are independent. Reviews led to fixes
for incomplete USDA serving metadata, ambiguous carbohydrate methods and
unexpected batch IDs, and for OFF localized images, locale handling and
empty failed searches. Native client futures now have a `Send` regression
test alongside the existing WASM-local provider evidence.

- `bash scripts/test/rust.sh` passed 94 offline tests, including 15 official
  provider fixture tests and one cross-provider core integration test.
- `cargo llvm-cov --locked -p <crate> --summary-only --fail-under-lines <gate>`
  passed the 85% official provider and 90% core/model line-coverage gates.
  Reported line coverage was OFF 93.06%, USDA 97.37%, core 95.87% and model 95.36%.
- Workspace WASM compile, WASM Clippy and `cargo audit --deny warnings` passed.
  `cargo package --locked --workspace --exclude openfood-provider-live-checks
  --allow-dirty` built and verified five crate archives. Fixture tests stay in
  the workspace and are excluded from the individual archives.
- Three ignored native checks ran through the production core and adapters.
  OFF search and Nutella barcode lookup passed. USDA text search, detail,
  native batch and exact GTIN lookup passed. The USDA credential stayed in
  the local test process and sanitized failures expose only status and code.
  Real browser transport against the provider endpoints and final release
  platform checks remain open.

## M05 checkpoint

[M05-T01](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/9),
`Expose the public Rust SDK and verify its crate archives` — The `openfood`
facade exposes the native async client, typed model and provider contract.
The official providers are independent dependencies. This covers the Rust API
and distribution portions of NFR-019–022, NFR-023–028 and NFR-029–034 and
preserves the M02–M04 functional tests.

- `bash scripts/test/rust.sh` passed 94 offline tests and one facade doctest.
- `RUSTDOCFLAGS='-D warnings' cargo doc --locked -p openfood --no-deps`,
  facade WASM Clippy, and `cargo audit --no-fetch --deny warnings` passed.
- `bash scripts/test/rust-packages.sh` verified six Cargo archives. A clean,
  offline Rust consumer using the extracted facade and no official provider
  printed `Oats [pantry]`. A separate fixture check installed the two extracted
  provider archives and registered them with the same core. The facade's
  dependency graph contains neither official provider. Package fixture tests
  are workspace-only. Optional registry metadata and the full native matrix
  remain release checks.
- The standalone source example also printed `Oats [pantry]`.

## M06 native Dart checkpoint

Tracked in [M06-T01](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/10)
under the [Dart SDK milestone](https://github.com/mehmetbahadirgungor/openfood-sdk/milestone/6).

`f322498` (`Build the native Dart SDK and custom-provider bridge`) covers the Linux native
slice of M06-T01. It adds the provider-independent Rust bridge, generated FRB
bindings and Dart `openfood` package, including typed food and nutrition,
query configuration, four async retrieval operations, pagination, lifecycle,
cancellation and Dart provider callbacks. It covers the native binding portions
of FR-001–014, FR-016–034 and NFR-019–022. The public Dart API uses `BigInt`
for model fields backed by Rust `u64`.

- `bash scripts/test/rust.sh` passed formatting, strict Clippy, 100 workspace
  tests, one doctest and the workspace build. Six bridge tests cover typed
  retrieval, lifecycle and cancellation, sanitized failures, nutrition and
  unsigned counters. `cargo audit --no-fetch` found no advisory in the
  locally cached database. `bash scripts/test/rust-packages.sh` still verifies
  the six Rust archives and their isolated consumer.
- `bash scripts/test/dart-native.sh` passed static analysis and 15 Dart VM
  tests, including six through compiled Rust FFI. `dart test -p vm,chrome
  test/models_test.dart` passed all nine model tests in both runtimes.
- Native line coverage excluding generated bindings was 82.16% for the Rust
  bridge (`cargo llvm-cov --locked -p openfood-dart-bridge
  --ignore-filename-regex 'frb_generated\.rs' --summary-only`) and 87.81%
  across executed Dart library files (`dart test --coverage`, followed by
  `coverage:format_coverage`; browser-only code requires browser execution).
- Independent reviews by the two contributing agents covered each other's
  areas. Fixes preserve 64-bit counts, align whitespace and timestamp
  validation, avoid starting already-cancelled callbacks, and retain only
  the Rust continuation on nonterminal search pages. The native callback
  test exercises `u64::MAX` in both counts and nutrient source indexes.
- The native checkpoint included shared built-in ranking. The follow-up
  ranking checkpoint covers the FR-015 custom callback.

## M06 browser checkpoint

`51eed70` (`Run the production Dart bridge in Chromium`) covers the browser execution
slice of M06-T01 and NFR-004–005 and NFR-019–022. It adds a static
WebAssembly bootstrap using programmatic asynchronous Dart loading and keeps
the Rust client and its futures on the originating browser context.

- `WASM_BINDGEN=target/openfood-tools/wasm-bindgen-0.2.130/bin/wasm-bindgen
  bash scripts/test/dart-browser.sh` passed with stable Rust 1.96.0, Dart
  3.15.0-122.0.dev and Chromium 158.0.8127.107. The release WASM ran eight
  concurrent requests, exact `u64::MAX` counters, two-page continuations,
  Dart and Rust cancellation, provider removal, close and client isolation.
  The test served static assets on loopback under a policy that enabled WASM
  compilation and restricted scripts and requests to the app's origin.
- `cargo clippy --locked -p openfood-dart-bridge --target wasm32-unknown-unknown
  --lib -- -D warnings` and the 15-test native Dart regression passed.
- Independent review reproduced the smoke test in a real-time browser session
  and confirmed that a virtual-time DOM snapshot exits before the async bridge
  finishes. The committed runner waits for a bounded terminal result.
- Firefox, Flutter Web, minimum supported runtime versions, and installed
  provider packages are separate validation gates.

## M06 custom ranking checkpoint

`46f8b69` (`Add async custom ranking to the Dart SDK`) covers the FR-015 callback slice
of M06-T01. The additive Rust ranker adapter accepts one batch of projected
records per page and keeps ranking, stable ties and grouping in Rust. The public
Dart callback returns exact signed 64-bit scores. Shared operation cancellation
applies during ranking and the Dart bridge drains callback replies safely.

- `bash scripts/test/rust.sh` passed 102 workspace tests, one doctest, formatting,
  strict Clippy, and the build. Rust tests cover projected ranking inputs,
  priority, sorted pages, stable ties, malformed score counts, cancellation and
  ranker release on close. Focused native and WASM Clippy and WASM checks passed.
- `bash scripts/test/dart-native.sh` passed analysis and 17 tests. New tests
  verify exact signed score bounds, sorting against provider priority, score
  count/overflow errors, callback exceptions, continuation and cancellation.
- `bash scripts/test/dart-browser.sh` passed the production release bridge with
  the new async ranking callback in Chromium, using pinned wasm-bindgen 0.2.130.
- Independent review checked ordering, projection, ranker release and
  cancellation across the shared Rust and Dart code. The Dart API documents
  that barcode ranking receives empty query text and that source candidates
  may outnumber final groups.

## M06 standalone Linux Flutter checkpoint

Tracked in [M06-T03](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/12).

`b42ccae` (`Add the standalone Flutter pantry example`) adds a separate Flutter app under
`examples/flutter`. It uses the production Dart package by path, loads the
compiled Linux bridge, and registers an offline Dart provider. It shows
typed search, nutrition and provider outcomes, follows pagination, handles
found and missing ID lookups, cancels requests and closes its client.

- On Flutter 3.50.0-0.3.pre, `flutter analyze`, `flutter test` with
  `OPENFOOD_DART_LIBRARY` set, and `flutter build linux --debug` with the
  native library path passed. All three widget tests ran against the
  production bridge or the controlled loader-failure fixture.
- Verified for Linux x86_64 with a checkout dependency. A clean installed
  consumer with packaged official providers, Firefox and Flutter Web
  validation, and mobile validation remain open.

## M06 independent native provider libraries

Tracked in [M06-T02](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/11).

`bbae83d` (`Load independent native OFF and USDA provider libraries`) adds a versioned
provider boundary for FR-018–024 and NFR-019–022. Each provider library owns its
handles, marshals canonical records and typed errors, and has no dependency on
the host core or the other provider. The existing host transport remains
responsible for physical HTTPS, cancellations, retries, rate limits, and
response caps. The common provider contract now supports owned quota names so
serialized source limits can be loaded without leaking storage.

- `bash scripts/test/rust.sh` passed 115 workspace tests, one doctest, strict
  Clippy, formatting and build. Eleven new wire tests cover projected values,
  batching, exact transport bytes, invalid versions and frames, and cancellation.
- `bash scripts/test/provider-native.sh` built separate OFF and USDA libraries
  and passed both offline dynamic-library tests on Linux x86_64. A single client
  verified source-specific quotas, OFF barcode lookup, USDA detail with an
  explicit zero and raw provenance, USDA batch outcomes, and cancellation after
  provider removal. `cargo check --locked -p openfood-provider-wire
  -p openfood-provider-native --target wasm32-unknown-unknown --all-targets`
  passed the portable wire build. `cargo audit --no-fetch` passed.
- Independent review informed stronger handle cleanup after malformed frames,
  replay rejection, cancellation ordering and closing a handle whose manifest
  is incompatible. Dart package delivery, browser provider delivery and the
  platform matrix remain open.

## M06 prebuilt native Dart packages

`962da8a` (`Install independent Dart provider archives on Linux`) adds `openfood_off`
and `openfood_usda` as separate packages and loads their versioned native
libraries into one Dart client. The Linux x86_64 prebuilt core is available
without either provider. In a compiled Dart application, the runtime loads
the selected SDK libraries staged beside its executable. Flutter's packaged
native release path still requires separate validation.

- `bash scripts/test/dart-packages.sh` built all three release archives and
  served them and their cached dependencies from a loopback Pub registry.
  Two isolated Dart consumers used the declared dependency constraints and
  an empty package cache at the start of the test. Core-only, combined provider
  registration and dispatch, and a standalone AOT bundle all passed. Cargo,
  rustc and rustup were absent from the consumer PATH.
- `bash scripts/test/provider-native.sh` passed three native integration tests.
  `bash scripts/test/rust.sh`, `bash scripts/test/dart-native.sh` with 17 tests,
  and the Chromium Dart bridge smoke test passed.
- Review led to an identity check before sending provider configuration,
  preflight rejection of duplicate or closed registrations before opening a
  library, verified standalone AOT asset lookup, and normal Pub version solving
  against the archive catalog.
- The archive smoke uses provider-rejected record IDs and loopback endpoints.
  The native library integration verifies successful data against the mocked
  shared HTTP transport. Firefox, Flutter Web, release Flutter package
  integration, mobile devices, and the remaining native target matrix are open.

## M06 independent Dart Web provider packages

`963f5a1` (`Install independent Dart provider modules in browsers`) adds compiled WebAssembly
modules and a separate static bootstrap to each official provider package. The
native loader and browser bridge now use the same bounded, versioned provider
frames and host HTTP policies. USDA Web registration requires a consumer-operated
HTTPS endpoint that supplies its own upstream credentials.

- `WASM_BINDGEN=target/openfood-tools/wasm-bindgen-0.2.130/bin/wasm-bindgen
  FIREFOX_BIN=/usr/bin/firefox bash scripts/test/dart-packages.sh --web` passed.
  Chromium 158.0.8127.107 and Firefox 161.0.1 loaded the SDK assets from the
  three installed Pub archives. The fixture verified OFF-only registration,
  deferred USDA loading, successful lookup with each module, an explicit zero
  nutrient, Fetch abort on cancellation and independent removal. Provider
  responses came from existing checked-in fixtures.
- `bash scripts/test/rust.sh` passed 115 tests and one doctest with formatting,
  strict Clippy and native builds. The three native provider library checks,
  17 Dart VM regression tests, focused WASM Clippy and `cargo audit --no-fetch`
  also passed. The archive check reran the Linux VM and standalone AOT consumers.
- Agent-authored common host and Web guest changes were reviewed against the
  integrated trace and test results. The browser site used the tested restrictive
  CSP. Real browser endpoint CORS, Flutter archive integration, other native
  targets and mobile devices remain separate gates.

## M06 standalone Flutter prebuilt consumer

`Verify prebuilt Dart archives in standalone Flutter` completes the local M06
acceptance slice for FR-001–006, FR-018–025 and NFR-019–022. The app uses the
three downloaded package archives in a separate Flutter consumer, with the
prebuilt Rust libraries selected outside the Flutter build.

- `bash scripts/test/dart-packages.sh --flutter` ran on Flutter 3.50.0-0.3.pre
  with Cargo, rustc and rustup absent from the Flutter consumer PATH. Analysis,
  all four Flutter tests and the Linux x86_64 release build passed. Flutter's
  test embedder requires explicit library paths. Installed standalone binaries
  also have the documented adjacent-library lookup path.
- Flutter Web release compiled without a CDN and reached its first frame with
  all three archive packages in Chromium and Firefox. It ran a fixture search
  and dispatched a validation case to each official provider before rendering.
  The same run repeated the Dart VM, AOT and Web archive checks.
- `bash scripts/test/dart-android-build.sh <NDK LLVM bin>` with NDK r28c linked
  three API 24 AArch64 Android shared libraries and checked their ELF headers.
  This host had zero ready Android targets, so no APK or physical runtime
  result is claimed. iOS and the remaining native target matrix are open.
- M06 meets the local roadmap check for binding, independent packaging and
  standalone Flutter integration. Release validation still requires the rest
  of the platform matrix, minimum supported versions, benchmarks and physical
  Android ARM64/iOS checks. The Linux Flutter release binary was built with
  installed libraries. The native Flutter runtime evidence is the test embedder.

## M07 production Python bridge

`f4b921c` (`Build the PyO3 core and asyncio provider bridge`) implements the model,
retrieval and custom provider slice of [M07-T01](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/13)
for FR-001–014, FR-016–025, FR-030 and NFR-010–025. It preserves shared Rust
validation and exact integer counts, supports independent native provider
libraries, and runs each Python callback on the initiating asyncio event loop.

- `PYTHON=python3 MATURIN=target/openfood-tools/python-packaging/bin/maturin
  bash scripts/test/python.sh` installed the prebuilt CPython 3.14 x86_64
  `manylinux_2_34` wheel offline in a fresh environment with Rust tooling
  absent from PATH. All 17 tests passed, including native library registration,
  custom provider dispatch, pagination, context propagation, cancellation and
  callback retention and collection. Both license files are in the wheel.
- An independent bridge review reproduced a pagination reference cycle,
  a cancellation race before provider dispatch and process-level exceptions
  escaping Python tasks. All three were corrected and regression-tested in
  the installed wheel.
- `bash scripts/test/rust.sh` passed formatting, strict Clippy, 115 tests,
  one doctest and the native workspace build. Ruff check and format check
  passed. `cargo audit --no-fetch` passed after updating PyO3 to 0.30.1 and
  its asyncio adapter to 0.30.0 to address findings in the earlier PoC pins.
- `coverage run --source=openfood -m unittest discover -s packages/python/openfood/tests`
  measured 95% Python statement coverage. The same tests against an
  instrumented wheel measured 84.10% Rust bridge line coverage using
  `llvm-profdata merge` and `llvm-cov report` over both binding source files.
- The local bridge checkpoint passed. Full M07 validation still requires
  separately installable official provider wheels, typed client/provider
  policy configuration and the custom ranker. Other platform and minimum
  interpreter checks remain open for the production matrix.

## M07 independent Python provider wheels

`ae57d4c` (`Install independent OFF and USDA Python wheels`) implements
[M07-T02](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/14) for
FR-018–025 and NFR-014–025. Each provider wheel holds its own prebuilt native
library, resolves only the compatible core package and leaves HTTP to the
shared Rust client. The USDA package supports local credentials and HTTPS
proxies. Both packages document provider-specific attribution and usage.

- `bash scripts/test/python.sh --providers` reinstalled the core wheel and
  passed 17 SDK tests. With setuptools 80.9.0 and auditwheel 6.8.2 the two
  provider wheels passed inspection as `py3-none-manylinux_2_34_x86_64`,
  including separate payloads, expected dependency metadata and both licenses.
- Fresh CPython 3.14 environments installed each provider independently
  through its declared core dependency and then installed both together.
  All three modes passed registration, dispatch and removal checks with
  Cargo, rustc and rustup absent from PATH. The USDA constructor also passed
  direct registration, invalid-key rejection and repr redaction checks.
- The three native provider integration tests used the exact libraries from
  the installed wheels. Both providers returned checked-in fixture foods
  through the mocked shared HTTP transport, and the tests passed source,
  zero-nutrient, batch and cancellation checks. The Python installation
  smoke used rejected record IDs and loopback endpoints.
- An independent contributor built and installed both wheels. The
  integrated script and staged sources were reviewed and verified locally.
  The Linux x86_64 M07-T02 checkpoint passed. The remaining platform and
  minimum Python release matrix stays open.

## M07 Python policies, custom ranking and standalone example

`1affbda` (`Complete Python policies, ranking and diagnostics`) finishes the production
API portion of [M07-T01](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/13).
It covers FR-015, FR-020–022, FR-026–034, FR-037–043 and NFR-008–025. The
Python API exposes per-client and provider settings using `timedelta`, shares the
Rust policy engine, and logs its redacted diagnostics to standard error. The
asyncio ranker scores projected candidates before grouping. Cache allocation
now grows with inserts instead of eagerly allocating the configured capacity.

- `bash scripts/test/python.sh --providers` passed 31 installed-wheel tests
  on both CPython 3.14 and CPython 3.10.22, with the core-only pantry example,
  independent and combined provider installs, `pip check` and three native
  library integration tests per interpreter. All Python consumers ran with
  no Rust tooling on PATH. Both core wheel tags target Linux x86_64 glibc
  2.34 or later. The Python 3.10.22 source build used verified upstream source
  and the host's OpenSSL 3 compatibility installation.
- Tests cover settings precedence, cache limits and invalidation, mandatory
  source quotas, timeout, retry and circuit behavior, per-client diagnostic
  levels and redaction, and cancellation and collection of stored rankers.
  An independent review reproduced a process-exit escape via an error
  subclass and found the missing output for local diagnostics. Both were
  corrected and regression-tested in the installed wheels.
- `bash scripts/test/rust.sh` passed formatting, strict Clippy, 116 Rust
  tests, one doctest and the workspace build. `bash scripts/test/dart-native.sh`
  passed 17 cache and bridge regression tests. Ruff check and format check,
  `cargo audit --no-fetch` and `git diff --check` passed.
- Installed core wheel coverage was 96% Python statements and 87.63% Rust
  bridge lines using Coverage.py and an LLVM-instrumented build. Local M07
  roadmap acceptance passed. The production OS/architecture and interpreter
  matrix, performance benchmarks and release artifacts remain M12 gates.
- The current metadata retains technical compatibility with Python 3.10.
  [Upstream support for that series ended October 1, 2026](https://www.python.org/downloads/release/python-31022/).
  Confirm the minimum supported Python release when finalizing the M12 matrix.

## M08 shared TypeScript models

`3f40c94` (`Add shared TypeScript food and result models`) covers the model portion of
[M08-T01](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/15) for
FR-001, FR-009–012, FR-016–017, FR-021 and FR-025 and NFR-012, NFR-016 and
NFR-019–022. The host models use camelCase, preserve source-specific keys and
carry exact SDK counters and source indexes as `bigint`. The existing Rust
models remain responsible for canonical validation and nutrition calculations.

- `TSC=<TypeScript 5.9.3 executable> bash scripts/test/javascript-models.sh`
  passed strict TypeScript compilation, declaration generation and five
  fixture tests on Node.js 22.23.1. The fixtures cover provenance, optional
  values, zero nutrients, full-width SDK integers, typed errors, result
  ordering and provider restrictions. The staged changes passed self-review.
- This checkpoint verifies the platform-neutral model codec. Rust-backed
  validation, calculations and pagination, Node and browser runtime binding,
  and prebuilt npm installations remain open.

## M08 native Node.js core boundary

`8e1195e` (`Bind the shared OpenFood client to Node.js`) implements the initial production
NAPI-RS runtime for [M08-T01](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/15).
It covers FR-001–014, FR-016–019, FR-021–022, FR-024–025 and FR-030 with
native Rust operations, trusted provider library registration and typed
failure packets. Dart and JavaScript now share the same integer conversion
for known unsigned SDK fields without rewriting provider-owned data.

- `bash scripts/test/javascript-native.sh` passed three addon integration
  tests on Node.js 22.23.1 and Linux x86_64. Tests cover shared Rust nutrition
  and GTIN validation, full-width source indexes, both native providers using
  loopback fixture configuration, client registry transitions and cancellation.
  All five TypeScript model tests passed again.
- Independent review verified concurrent lookup and orderly close in three
  Node workers. It reproduced silent truncation of invalid priority numbers.
  The bridge now validates signed 32-bit bounds before updating the registry,
  with regressions for overflow, fractions and nonfinite values. A raw
  cancellation watcher keeps its Node process alive until cancellation. It
  remains an internal operation primitive and requires scoped cancellation
  in the public TypeScript client.
- `bash scripts/test/rust.sh` passed formatting, strict Clippy, 116 tests,
  one doctest and the workspace build. `bash scripts/test/provider-native.sh`
  passed three tests with successful fixture responses. `cargo audit --no-fetch`
  passed. The Dart regression ran 17 native tests and the Chromium Web bridge
  smoke test, with a separate WASM compile check.
- The native boundary passes this local checkpoint. Custom JavaScript
  callbacks and ranking, typed public client, prebuilt npm installation,
  browser support and the release target matrix remain open.

## M08 Node.js callbacks and prebuilt core package

`896f9e8` (`Package the typed Node.js core with provider and ranking callbacks`) advances
[M08-T01](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/15) for
FR-015, FR-023, FR-025, FR-030 and NFR-008–013 and NFR-019–025. The TypeScript
client uses public `AbortSignal` requests, holds application providers for
pending work, and releases callback cycles through weak native adapters.
The npm entry point loads the addon lazily for the executing platform.

- `TSC=<TypeScript 5.9.3 executable> bash scripts/test/javascript-native.sh --package`
  passed six addon fixtures, four tests against an offline-installed release
  package, an installed TypeScript declaration check and the standalone pantry
  example. The Node.js 22.23.1 Linux x86_64 consumer PATH held only Node and npm.
  Both licenses were present in the 3.3 MB core archive.
- Review verified three Worker instances exit after host callbacks without
  closing their clients, normal termination during a pending callback, and
  identical package checksums from identical staged inputs. It identified
  caller listeners suppressing request cancellation, malformed capabilities
  producing untyped errors and missing batch partial status. Regression tests
  cover all three corrections. A separate regression verifies cancellation
  of an admitted loopback HTTPS request when the client closes.
- A race in the shared Rust core let work finish on the final poll after
  cancellation. The core now rechecks cancellation and client shutdown
  before returning that work. `bash scripts/test/rust.sh` passed 117 tests,
  one doctest, strict Clippy and the workspace build. The 17 Dart VM and
  31 Python installed-wheel regression tests passed. Five TypeScript model
  fixtures, `cargo audit --no-fetch` and `git diff --check` passed.
- Typed policy settings and diagnostic output remain open for JavaScript,
  along with the browser entry point, official provider npm packages and
  production platform and performance validation.

`79cbba5` (`Retain admitted JavaScript callbacks across provider removal`) protects
registrations admitted after a pending operation starts. Independent review
reproduced garbage collection of a provider before its native callback could
dispatch. The new regression failed against the earlier installed package and
passed with retention of removed providers until pending operations settle.
`bash scripts/test/javascript-native.sh --providers` reran six addon tests,
five installed core tests, the declaration check, and the standalone example.

## M08 independent Node.js provider packages

`b04f4d0` (`Verify independent OFF and USDA npm installs`) covers the Node portion of
[M08-T02](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/16) for
FR-018–025 and NFR-014–025. Each provider has its own package and native
library. Both declare the compatible core as a peer so registration uses a
single shared core instance. USDA configuration is kept out of inspection.

- `TSC=<TypeScript 5.9.3 executable> bash scripts/test/javascript-native.sh --providers`
  passed the core checks and independent OFF, USDA, and combined installs on
  Node.js 22.23.1 with npm 10.9.8. Each consumer resolved npm packages offline
  with only Node and npm on PATH. The installed declaration check, peer
  resolution, dual licenses, HTTPS override validation and credential
  redaction passed. An independent contributor also built and installed the
  archives on this platform.
- The three native Rust provider checks passed against the exact installed
  libraries. Successful food, source and nutrition values came from the
  checked-in HTTP fixtures. The npm dispatch tests used rejected record IDs
  and loopback endpoints.
- The Node portion of M08-T02 passed on Linux x86_64. The browser modules and
  remaining target matrix still require verification.

## M08 Node.js policies and local diagnostics

`56adfa2` (`Share Python and JavaScript client policies`) advances M08-T01 for
FR-020–022, FR-026–034, FR-037–043 and NFR-008–018. Node.js takes typed
settings in whole milliseconds and uses the same Rust decoder, policy
validation and scoped redacted diagnostics as Python.

- `bash scripts/test/javascript-native.sh --providers` passed six addon
  tests, seven installed Node.js tests, the declaration check, the pantry
  example and all three provider installation modes. Regression tests cover
  registration defaults and priority, cache bounds and invalidation, source
  quotas, typed invalid policy values and redacted diagnostics per client.
- `bash scripts/test/python.sh` passed all 31 installed CPython 3.14 tests
  and the pantry example after moving the shared decoder. `bash scripts/test/rust.sh`
  passed strict Clippy, 117 tests, one doctest and the workspace build.
  `cargo audit --no-fetch` and `git diff --check` passed.

## M08 direct browser WebAssembly and dual-runtime npm packages

`587e73d` (`Validate direct browser JavaScript and independent WebAssembly providers`)
completes the local M08 slice of M08-T01 and M08-T02 for FR-001–043 and
NFR-008–025. The browser uses wasm-bindgen and the same TypeScript facade,
Rust operations and host-provider packets as Node.js. Core and provider
assets are separate. Browser policy diagnostics use the local console.

- `bash scripts/test/javascript-browser.sh` built and installed the three
  dual-runtime archives with only Node and npm on the install consumer PATH.
  The declarations passed TypeScript 5.9.3 in NodeNext and browser bundler
  mode. The same archives passed seven installed Node.js tests and combined
  provider dispatch, then ran offline fixture retrieval in Chromium
  158.0.8127.107 and Firefox 161.0.1 under a restrictive CSP.
- Browser fixtures checked custom provider pagination, ranking, exact
  `bigint` counts, registry policy defaults, redacted per-client diagnostics,
  deferred USDA module loading, successful OFF and USDA retrieval, zero
  nutrients and actual Fetch abort propagation. The fixture served
  deterministic source responses with no live provider credentials.
- Independent review found that an incompatible WASM module could leave
  the generated initializer unusable and that the OFF browser declarations
  selected a Node-only type through a shared import. Regression checks cover
  pre-instantiation ABI validation and successful retry, and browser-condition
  compilation from the installed archive.
- `bash scripts/test/javascript-native.sh --providers` repeated six addon
  and seven installed Node.js tests, the separate provider packaging and
  Rust fixture tests. Node's coverage runner measured 84.55% installed
  TypeScript-generated JavaScript lines and LLVM measured 93.30% Rust lines
  in the native JavaScript binding. `bash scripts/test/rust.sh` passed 117
  tests and one doctest, with strict native and targeted WASM Clippy checks.
- Local M08 roadmap acceptance passed. Native release targets, supported
  minimum versions, browser coverage and real upstream browser deployment,
  and benchmarks remain production release validation items.

## M09 shared UniFFI bridge

`d0529a8` (`Bind the shared OpenFood client through UniFFI`) advances
[M09-T01](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/17)
for the shared API and lifecycle portions of FR-018–043 and NFR-008–025.
UniFFI 0.33.0 exposes the Rust client, typed error payloads, search
continuations, normalization, unit conversion, nutrition calculations and
policy configuration. Host callbacks and rankers share the Rust provider
wire format. Official native providers load separately through the
versioned provider ABI.

- `SWIFTC=<Swift 6.4.3 compiler> timeout 90s bash scripts/test/swift-uniffi.sh`
  passed on Linux x86_64. The script compiled the generated module and
  fixture application in Swift 6 mode. The executable used a Rust-free
  PATH and verified pagination, exact unsigned result counts and signed
  ranking scores, provenance precision, error redaction, cancellation
  after provider removal, native library dispatch with rejected record
  IDs and client shutdown.
- `bash scripts/test/rust.sh` passed 117 tests, one doctest, strict
  workspace Clippy and the workspace build. Strict Clippy also passed for
  the optional UniFFI generator. `cargo audit --no-fetch` reported no
  vulnerabilities and one informational warning for unmaintained
  `basic-toml`, a transitive dependency of the optional build-time
  generator (RUSTSEC-2026-0374). The bridge received self-review.
- The typed Swift API, SwiftPM core and provider package installation,
  native positive retrieval through Swift, and the Apple target and
  device validation remain open. M09 acceptance remains pending.

## M09 typed Swift data model

`7eba144` (`Expose typed Swift food, nutrition, and query values`) advances M09-T01
for FR-001–017, FR-026–034 and NFR-008–010. The Swift values use the
shared Rust wire representation and preserve optional food fields,
distinct nutrition reference sets, exact source counters and timestamps,
and reported zero values. Raw source and extension content is available
explicitly and omitted from ordinary food inspection.

- `SWIFTC=<Swift 6.4.3 compiler> bash scripts/test/swift-models.sh`
  passed on Linux x86_64 with warnings treated as errors. The fixture
  application imported a separately built Swift module. The common food
  fixture, custom units and qualifiers, exact integer boundaries,
  omitted query overrides, and typed partial and batch outcomes passed.
- These changes received self-review. Client and callback integration,
  native unit conversion and scaling through the typed API, SwiftPM
  package installation and Apple target checks remain open.

## M09 Swift client and callbacks

`2248d0b` (`Connect the typed Swift client and provider callbacks`) advances M09-T01
for FR-001–043 and NFR-008–018. The async Swift client routes through the
shared Rust client. The provider protocol has typed operations, resolved
query settings, explicit capability declarations and a cancellation signal.
The client translates Swift task cancellation to the Rust token and
keeps an admitted registration alive through replacement. Typed policy
settings, ranking, unit conversion and nutrition scaling use the same
Rust implementation as the other SDKs.

- `SWIFTC=<Swift 6.4.3 compiler> bash scripts/test/swift-models.sh` and
  `timeout 55s bash scripts/test/swift-uniffi.sh` passed on Linux x86_64.
  The typed application verified all four operations, exact count and
  rank values, partial and missing outcomes, cache invalidation, source
  restrictions, sanitized callback errors, and nutrition calculation.
  It verified cancellation by both `Task.cancel()` and client close, and
  allowed an admitted callback to finish after its registration was
  replaced, then confirmed the removed provider was released. The raw
  bridge consumer also passed. These changes received self-review.
- SwiftPM core and provider installation, positive native provider
  fixture retrieval, Apple targets, coverage and benchmarks are open.

## M09 SwiftPM distribution and independent native providers

`34a2d95` (`Package the SwiftPM core and independent native providers`) completes
local M09 roadmap acceptance for M09-T01. The three archives carry their
own source wrapper, prebuilt native component and dual code licenses.
OFF and USDA share the caller's OpenFood client, and each loads the
versioned ABI from its own installed library. Covers FR-018–034, FR-043
and NFR-018–025 for this installation path.

- `bash scripts/package/swift.sh <output-directory>` produced the three
  Linux x86_64 archives. `SWIFT=<Swift 6.4.3 executable>
  SWIFT_PACKAGE_BUILD_SYSTEM=native timeout 140s bash
  scripts/test/swift-packages.sh <archives>` passed SwiftPM core-only,
  OFF-only, USDA-only and combined consumers with Cargo and rustc absent
  from their PATH. The native build system retained the compatibility
  library paths needed by the Ubuntu Swift toolchain on this Arch host.
- SwiftPM verified provider discovery and isolation, HTTPS validation,
  credential redaction, typed dispatch and an actual loopback TLS failure.
  All three Rust native provider fixture tests passed against the exact
  unpacked SwiftPM binaries, including successful OFF and USDA nutrition
  mapping. The Swift tests did not use live credentials or upstream calls.
- `bash scripts/test/rust.sh` passed 117 tests, one doctest, workspace
  strict Clippy and the workspace build. `cargo audit --no-fetch` reported
  the existing optional generator maintenance advisory and no vulnerabilities.
  Bash syntax checks and `git diff --check` passed. Self-review checked
  the separate package dependency graphs and the provider ABI lookup.
- The Apple packaging path targets macOS 13 and iOS 16 using a static core
  XCFramework and an independent embedded dynamic framework per provider.
  Apple SDK builds, Swift/Xcode minimums, simulator and physical-device
  installation, coverage, benchmarks and public SwiftPM distribution remain
  unverified. Xcode and an iOS device were unavailable on this host.

## M10 Kotlin and Java UniFFI bridge

`ffdb51a` (`Verify the shared UniFFI bridge from Kotlin and Java`) advances
[M10-T01](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/18)
for the JVM FFI, lifecycle and callback portions of FR-018–039 and
NFR-008–018. The internal Rust bridge names async shutdown separately
from UniFFI's generated `AutoCloseable.close()`. This resolves a
reproduced Kotlin compilation error and preserves Swift's public `close()`.

- `timeout 100s bash scripts/test/kotlin-uniffi.sh` with Kotlin 2.2.21,
  JNA 5.17.0, coroutines 1.8.0 and OpenJDK 17.0.21.1
  passed both generated consumers on Linux x86_64 and a Rust-free runtime
  PATH. Kotlin verified paging, exact counts and scores, typed errors,
  explicit cancellation and coroutine cancellation after provider removal.
  Java verified an asynchronous callback on a JVM worker and Rust shutdown.
- `timeout 140s bash scripts/test/swift-uniffi.sh` reran the raw and
  public Swift 6.4.3 consumers successfully. Rust formatting, strict
  Clippy for the bridge and generator, and `git diff --check` passed.
  These changes received self-review.
- The typed Kotlin API, Java CompletableFuture facade, provider packages,
  Maven installation and production Android validation remain open.

## M10 Kotlin and Java data model

`1a4ea3e` (`Expose the typed Kotlin and Java food model`) advances M10-T01 for
FR-001–017, FR-026–034 and NFR-008–010. The public JVM types retain
provenance, exact unsigned counters through `BigInteger`, custom units
and nutrient IDs, distinct nutrition bases, and explicit zero values.
Kotlin and Java share these types and Kotlin serialization 1.9.0 handles
their wire representation. Java has direct constructors and a query builder.

- `timeout 95s bash scripts/test/kotlin-models.sh` passed the common food
  fixture and a separately compiled Java consumer on OpenJDK 17. The
  checks cover source timestamps, zero and missing values, native query
  field names, tagged partial and batch outcomes, redacted inspection,
  round-trip preservation of `UInt64.max`, and overflow rejection.
  Kotlin and Java compiled with warnings treated as errors.
- These changes received self-review. The public async clients and
  provider contract integration remain open.

## M10 Kotlin client and Java futures

`89d2066` (`Connect Kotlin coroutines and Java futures to the shared SDK`) advances
M10-T01 for FR-001–043 and NFR-008–018. Kotlin uses suspend operations
and Java uses CompletableFuture and CompletionStage with the same typed
models, provider registry, result semantics and Rust policies. The
adapter bounds cancellation signals to their callbacks and releases
unneeded or explicitly closed continuation handles.

- `timeout 95s bash scripts/test/jvm-client.sh` passed on Linux x86_64
  with Kotlin 2.2.21, JNA 5.17.0, coroutines 1.8.0, serialization 1.9.0
  and OpenJDK 17.0.21.1. Kotlin verified routing all four request types,
  exact counts and ranking scores, projection, cache invalidation,
  redacted errors, callback replacement, coroutine cancellation and
  cancellation on close. Java verified pagination, source precision,
  CompletableFuture cancellation through the provider's own future,
  async close and typed failures. Both consumers had Rust tools absent
  from PATH. These changes received self-review.
- Maven and Android AAR installation, separate official JVM provider
  packages, physical-device verification and release measurements remain open.

## M10 Maven core and independent providers

`e048edb` (`Package the JVM core and independent Maven providers`) advances M10-T01
for FR-018–034, FR-043 and NFR-018–025. The JVM artifacts use the
`org.openfood` group. Both provider JARs depend on the core and contain
one native library each. JNA resolves the packaged resources and the
shared ABI confirms the provider identity before passing configuration.

- `timeout 150s bash scripts/package/jvm.sh <output-directory>` produced
  the three JARs and Maven POMs on Linux x86_64. `timeout 180s bash
  scripts/test/jvm-packages.sh <artifacts>` with Maven 3.9.12 passed isolated
  core, OFF-only, USDA-only and combined installs. Maven re-resolved the
  dependencies offline, and then the Kotlin and Java consumers compiled
  and ran with Rust tooling absent from PATH. The three successful native
  Rust fixture checks used the exact provider libraries from those JARs.
- Both code licenses were present in each artifact. Swift and JVM
  packages use the same Rust provider ABI. The Maven tests consumed
  checked-in fixture data and invalid IDs with no live provider credentials.
  These changes received self-review.
- Production Android AARs, device verification, other desktop JVM targets,
  a multi-platform JVM release artifact and release measurements remain open.

## M10 Android AAR packaging and device integration

`9a635b5` (`Bundle the Kotlin and Java SDK and providers for Android`) completes
local M10 integration acceptance for M10-T01. Three independently
packaged AARs contain the core, OFF, and USDA components. Android uses
its class loader to locate the absolute path of each installed provider
inside the uncompressed APK. Rust still verifies the ABI and provider
identity. Generated Android bindings select UniFFI's Java 8 compatible
ownership support so they do not need the newer Android reference fence.

- `timeout 150s bash scripts/package/jvm.sh --android <output-directory>`
  linked Rust x86_64 and ARM64 with NDK 28.2.13676358 and confirmed 16 KiB
  ELF segment alignment. The Gradle consumer assembled with Kotlin 2.2.21,
  AGP 9.3.1, Gradle 9.5.0, and JNA 5.17.0. `zipalign -c -P 16 4`
  passed on the consumer APK. Neither consumer build nor runtime needed Rust.
- `ANDROID_TEST_ABIS='x86_64 arm64-v8a' timeout 200s bash
  scripts/test/jvm-android.sh <archives>` passed both installs on an
  Android API 36 x86_64 emulator. `primaryCpuAbi` confirmed the selected
  architecture for each run. The Kotlin production client fixture passed
  on ART, and Java verified its future callback and separate OFF/USDA
  provider dispatch. ARM64 used emulator translation. The host had no
  physical Android device connected.
- The first emulator run exposed the need to supply an absolute path for
  bundled libraries. The corrected version passed on both architectures.
  Self-review and Bash syntax and diff checks passed. Physical ARM64,
  minimum API 24 runtime, 16 KiB page-size runtime, and broader release
  matrix validation remain open.

## M11 native C ABI and C# interop

`991ec13` (`Bind the shared Rust SDK through the C# C ABI`) advances M11-T01 for
FR-018–043 and NFR-008–018 at the interop boundary. C# uses source-generated
P/Invoke, SafeHandle and completion Tasks. Rust owns provider registration
lifetimes and the pending callback registry. UniFFI and the C ABI share the
provider and ranker packet adapter. The .NET 10 LTS build targets the
currently supported .NET LTS generation.

- `DOTNET=<SDK 10.0.404 executable> timeout 120s bash
  scripts/test/csharp-bridge.sh` passed on Linux x86_64. The standalone
  run had no Rust tools on PATH and verified paging, exact source counts
  and ranking, unit conversion, sanitized failures, cancellation, and
  64 concurrent callbacks completing after provider removal and client
  handle disposal. The project compiled with warnings treated as errors.
- `bash scripts/test/rust.sh` passed 117 tests, one doctest, strict Clippy
  and the workspace build. The Swift and generated Kotlin/Java UniFFI
  consumers passed again after moving the shared callback adapter. Bash
  syntax checks and `git diff --check` passed. These changes received
  self-review.
- The typed .NET client, independently installable NuGet packages, full
  C# runtime matrix and release measurements remain open.

## M11 typed C# data model

`d3b32aa` (`Expose the typed C# food, nutrition, and request model`) advances
M11-T01 for FR-001–017, FR-026–034 and NFR-008–010. C# records share
the Rust wire model and preserve exact unsigned counts, timestamps,
source-specific units, distinct nutrition references and reported zero.
Tagged results retain provider failures and missing records separately.

- `DOTNET=<SDK 10.0.404 executable> timeout 100s bash
  scripts/test/csharp-models.sh` passed the shared food fixture, custom
  labels, numeric precision, unknown food type, query overrides, redacted
  inspection and typed partial and batch outcomes. The SDK library also
  built with zero warnings. These changes received self-review.
- Client, provider and NuGet package integration testing remain open.

## M11 typed asynchronous C# client

`4461250` (`Connect C# tasks, provider callbacks, and SDK policies`) advances
M11-T01 for FR-001–043 and NFR-008–018. The async C# client projects
Rust's typed results and errors, accepts CancellationToken and provides
async shutdown. Native utility calls validate data, convert units and
calculate nutrition without creating a client. Async providers and ranking
callbacks use signed 64-bit scores and preserve the source data model.

- `DOTNET=<SDK 10.0.404 executable> timeout 120s bash
  scripts/test/csharp-client.sh` passed on Linux x86_64. The standalone
  consumer used all four request types, pagination, registry and cache
  control, custom ranking, exact unsigned counts, typed partial/batch
  outcomes, redaction, native utilities, caller cancellation and close
  during an active callback. Both SDK and consumer built with no warnings.
- Model and raw interop regression checks passed again. Rust formatting,
  strict Clippy for the C ABI, shell syntax and diff checks passed. These
  changes received self-review.
- NuGet installation, independent official providers, other C# targets
  and release measurements remain open.

## M11 NuGet core and independent providers

`Package and verify the independent OpenFood NuGet providers` completes
local M11 roadmap acceptance for M11-T01. FR-018–034, FR-043, and
NFR-018–025 are covered through the installed .NET packages. OFF and USDA
have separate packages with an exact v0.1.0 core dependency. Their
managed wrappers resolve trusted native assets in the .NET package search
directories and Rust validates the provider identity before opening it.

- `DOTNET=<SDK 10.0.404 executable> timeout 135s bash
  scripts/package/dotnet.sh <output-directory>` produced the three
  Linux x86_64 packages. `timeout 135s bash scripts/test/dotnet-packages.sh
  <artifacts>` passed offline core-only, OFF-only, USDA-only and combined
  consumer builds and runs with Rust tools absent. Each package included
  both code licenses and a README, with one runtime native library.
- The combined and separate consumers passed typed native dispatch,
  registry isolation, source policy and credential redaction. Three Rust
  contract tests ran positive provider fixture responses against the exact
  NuGet binaries. No live provider credentials or calls were used.
- These changes received self-review. The full .NET platform matrix,
  language and ABI coverage, release measurements, and public packaging
  remain release validation items.

## M12 local release validation

`Establish M12 release validation and record open gates` covers the local
release-readiness checkpoint in [M12-T01](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/20).
The acceptance slice covers native provider and binding parity (FR-018–034,
FR-043), performance (NFR-005–007), safety and reliability (NFR-008–018), and
coverage, packaging and documentation (NFR-019–034). The
[release validation report](docs/release-validation.md) records the measured
evidence and open requirements separately.

- Added root contribution, security and changelog documentation and linked
  all seven SDK guides from the README. `cmp CHANGELOG.md <(bash
  scripts/release/changelog.sh cf3e356 ad9260c)` passed. That range is the
  implementation baseline before the M12 validation checkpoint.
- `bash scripts/test/rust.sh`, `bash scripts/test/provider-native.sh`, the
  Swift model and client consumers, `bash scripts/test/jvm-client.sh` and
  `bash scripts/test/csharp-client.sh` passed. Rust common model and both
  provider coverage thresholds passed. Swift, JVM and managed C# cleared
  their measured Linux SDK thresholds. Rust core remains below its gate.
- `bash scripts/test/rust-packages.sh` initially used stale unpacked Cargo
  registry contents. A fresh verification target per run resolved the package
  build failure. All six crate builds and the two offline consumer checks
  passed on the rerun.
- The M12 report records the native benchmark, common-model fuzzing, Miri,
  history secret scan, dependency audit and workflow lint. Independent review
  examined the tests, harnesses and contribution documentation. It confirmed
  benchmark and fuzz scope, and review feedback led to clearer throughput
  labeling and an assertion for the expected grouping workload. Its separate
  NuGet review reran the installed-package test on the M11 code baseline.
- Local checks are partial M12 evidence. The full matrix, physical devices,
  deployment and final independent review and approval remain open.

### M12 isolated coverage and verified package artifacts

`Verify local release artifacts and Flutter Android ARM64` adds independent
artifact and mobile validation evidence for M12-T01 (NFR-010, NFR-019–026 and
NFR-029–034).

- Isolating `CARGO_TARGET_DIR` for the same Rust core tests resolved the
  shared coverage directory's low result. `cargo llvm-cov --locked -p
  openfood-core --summary-only --fail-under-lines 90` passed at 96.96%.
  The Linux Rust C ABI passed its 80% target at 84.94% when exercised by
  the typed C# consumer.
- Retained exact Dart, npm and Python install-test artifacts and assembled
  the scope-tested packages for all seven ecosystems. `sha256sum --strict
  --check SHA256SUMS` passed on 35 archives and metadata files, including the
  standalone Flutter APK. The local set also records 34 embedded native
  and WASM hashes. Selected local validation logs passed Gitleaks review.
- `bash scripts/test/flutter-android-release.sh <NDK tools> <output>` built
  the ARM64 APK. Independent review reran the signature, ZIP alignment and
  packaged bridge checks. The installed APK checksum matched on Android
  API 36 with ARM64 translation. The pantry app passed search, pagination and
  record-ID lookup. The emulator used 4 KiB runtime pages. Physical Android
  ARM64 and iOS runs remain mandatory.

`Record Linux coverage for the shared UniFFI bridge` completes the native
Linux coverage check for the Swift and JVM bridge under M12-T01 (NFR-010,
NFR-021 and NFR-026). The typed Kotlin and Java consumers passed against an
instrumented `openfood-uniffi` build and reached 80.13% line coverage. The
normal Swift client passed. Its first instrumented run failed during process
startup with library-path substitution. Preloading the instrumented bridge
let the Swift fixture pass and raised combined coverage to 83.50%.
`cargo llvm-cov report -p openfood-uniffi --summary-only --fail-under-lines 80`
passed on Linux x86_64.

### M12 audit remediation checkpoint

Commits `4863953`..`12d1dd4` on `implementation/mvp` remediated all 62 findings
from the independent pre-release engineering audit tracked in
[AUDIT_REMEDIATION.md](AUDIT_REMEDIATION.md) (with `H-04` verified false
positive on Swift 6.4.3 and `H-13` partially valid and clarified):

- **Core, official providers & FR-028 fallback (`U-01`):** Implemented
  configurable fallback (`FallbackTrigger`, `FallbackConfig`,
  `QueryOptions.fallback`) across the Rust core and all six host SDKs. Fixed
  half-open circuit probe recovery, custom-provider HTTP quota accounting,
  `Food::select_language` partial-variant & BCP-47 fallback, Basic-profile
  `Localization` retention, bounded 16 MiB cache eviction, USDA `X-Api-Key`
  header transport + `EnergyKj`/`2047`/`2048` mapping, and OFF unit casing +
  unsolicited Basic detail removal.
- **Cross-SDK parity, wire bounds & FFI safety (`U-04`):** Bounded
  `provider-wire` HTTP frames/concurrency, enforced `catch_unwind` across
  native/C# ABIs, wired `local_diagnostics` and policy inheritance in Dart,
  enforced strict record validation and browser factory guards in JS/TS,
  fixed JVM `close`/`CoroutineScope` lifecycle, added typed `NutritionSet`
  helpers across JS/Swift/JVM/C#, and verified Node.js `worker_threads`
  concurrency plus non-HTTPS provider override rejection in
  `installed.test.mjs` and `installed-providers.mjs`.
- **Cross-language compatibility & Linux coverage (`C-05`, `U-02`, `L-06`):**
  Added the shared offline ephemeral-TLS compatibility suite
  (`scripts/test/compatibility.sh`) passing across all seven ecosystems. See the
  targeted checkpoint below and
  [release validation](docs/release-validation.md#-coverage-and-regression-tests)
  for current Linux x86_64 and Rust Wasm coverage.
- **Security, packaging, notices & manual CI:** Expanded `tests/fuzz/` to four
  targets (`common_model`, `off_parser`, `usda_parser`, `wire_codec`; 0 crashes
  via `scripts/test/release-fuzz.sh`), ran `openfood-provider-native` under
  Miri (`4/4` unit tests OK; `3` dynamic-library tests ignored under Miri),
  added `deny.toml` + `.cargo/audit.toml` (`cargo audit --no-fetch --deny warnings`
  PASS), verified deterministic `THIRD_PARTY_NOTICES.txt` bundling across all
  seven ecosystems (`third-party-notices.py --check`), completed ODbL Section
  7.3.1 review, enabled CMake Flutter Linux auto-bundling (`U-05`), aligned
  canonical GitHub repository URLs (`https://github.com/mehmetbahadirgungor/openfood-sdk`),
  and replaced stale PoC workflows with three `actionlint`-clean
  manual-dispatch CI workflows (`0` hosted CI minutes used).
- **Performance baselines & developer experience (`U-03`, `H-21`):** Fixed
  `benchmark.rs` multi-thread Tokio + `Barrier`/`JoinSet` concurrency,
  verified flat RSS across 2,000 bounded-cache churn searches (`47,152 ->
  47,152 KiB`), collected loopback HTTPS E2E, all 6 FFI, JS/WASM V8, and
  native/WASM raw+gzip binary size baselines via
  `scripts/test/release-benchmarks.sh`, added standalone pantry examples for
  `examples/{swift,jvm,dotnet}` (`Rolled oats (pantry)`), and fixed packaged
  README links/snippets plus `CHANGELOG.md`.

### Post-remediation checkpoint (`f0fc6d0`..`63c1cd1`)

Commits `f0fc6d0`, `00d2f59`, `1c368e4`, and `63c1cd1` on `implementation/mvp`
addressed the findings identified in the post-remediation audit at
`d131418`. The measurements in this checkpoint are historical. The later
targeted audit at `6c275e7` found additional local failures:

- **Core, localization, cache, & adapters (`f0fc6d0`):** Fixed OFF
  mixed-language relabeling (`model.rs`), exact-before-prefix language lookup
  (`openfood-types/src/food.rs`), `response_cache.rs` byte accounting and
  removed-provider late-write/eviction prevention (`RegisteredMeta.active`),
  `FoodProjection::nutrients` gating in `completeness()`, `>1h` `Retry-After`
  preservation (`http.rs`/`resilience.rs`), removal of USDA `brandOwner` ->
  `manufacturer` mapping (`openfood-usda/src/model.rs`), and `Method::HEAD`
  content-length check bypass (`transport/{browser,native}.rs`).
- **Host SDK parity & exported APIs (`00d2f59`):** Restored JS `encodeFood` on
  both `node` and `browser` entries, aligned JS `maxAttempts: 0` fallback and
  cross-realm `AbortSignal` support (`client.ts`), disambiguated
  `new JavaOpenFoodClient(null, null)` (`JavaClient.kt`), added Swift/C# host
  model validation prior to wire serialization (`Nutrition.{swift,cs}`,
  `Food.{swift,cs}`), and matched Python `_timestamp` validation to
  `jiff::Timestamp::from_str`.
- **Packaging, notices, CI workflows & path hygiene (`1c368e4`):** Enabled
  dual Node+Web JS bundling by default in `scripts/package/javascript.sh`,
  enforced non-empty native libs in NuGet `VerifyOpenFoodNativeAssets` and
  `-p:PackageOutputPath`, pinned `rust-version = "1.91"` and aligned CI
  workflows to `1.96.0` + `+1.91.0` MSRV check + non-Linux Python venv
  install-before-test + `RC_VERSION`/Web/JVM/Swift artifact staging in
  `release-candidate.yml` (all strictly `workflow_dispatch:`), embedded full
  verbatim `ring` ISC/BoringSSL texts in `THIRD_PARTY_NOTICES.txt`, added
  `scripts/package/remap-rustflags.sh`, and removed all host-local home paths
  (`0` `$HOME` matches across repo).
- **Linux x86_64 coverage & final verification (`63c1cd1`):**
  - Production-only Rust lines (isolated `cargo llvm-cov --no-cfg-coverage`,
    excluding inline `#[cfg(test)]` & `frb_generated.rs`): `openfood-types`
    `97.50%`, `openfood-provider` `99.46%`, `openfood-core` `97.18%`,
    `openfood-off` `95.55%`, `openfood-usda` `98.15%`,
    `openfood-provider-wire` `96.84%`, `openfood-client-wire` `90.48%`,
    `openfood-provider-native` `90.65%`, `openfood-dart-bridge` `94.73%`.
  - Foreign-harness Rust bridges (`--no-cfg-coverage`): `openfood-csharp`
    `84.98%`, `openfood-uniffi` `80.47%`, `openfood-python` `91.90%`,
    `openfood-javascript` `83.98%`.
  - Host SDKs: JavaScript full 11-file Node V8 + Chromium CDP surface `82.62%`
    (`1269/1536`), Python `96%` (`1312/1362` stmts across `openfood`,
    `openfood_off`, `openfood_usda`), Swift `90.04%` (`841/934`), JVM `87.49%`
    (`895/1023`), C# `82.40%` (`782/949`), Dart `87.36%` (`1009/1155`).
  - Final local sweep: `bash scripts/test/rust.sh` (42 test suites: `146`
    passed, `7` ignored), `wasm32-unknown-unknown` Clippy (`-D warnings`),
    `bash scripts/test/compatibility.sh` (all 7 ecosystems), `cargo +nightly
    miri test --locked -p openfood-provider-native` (`4/4` unit tests + `3`
    dynlib tests ignored), `cargo audit --no-fetch --deny warnings`,
    `python3 scripts/package/third-party-notices.py --check`,
    `actionlint .github/workflows/*.yml`, `gitleaks git --log-opts="d131418..HEAD"`,
    `rg -F "$HOME" .` (`0` matches), and an independent read-only
    audit of `d131418..63c1cd1` (`CLEAN`) all passed.

### Targeted acceptance remediation of `6c275e7`

| M12 task and requirements | Correction | Verification | Commit |
| --- | --- | --- | --- |
| M12-T01, NFR-018, NFR-025, NFR-026 | Set the workspace and fuzz manifest floor to serde_json 1.0.157, refresh both committed lockfiles, and version the internal binding dependencies under the existing deny policy. | Fresh `cargo audit --deny warnings` passed. `cargo-deny --locked check` passed advisories, bans, licenses, and sources. Explicit `cargo +1.91.0 check --locked --workspace --all-targets --all-features` passed. | `dbf7135` |
| M12-T01, FR-010, NFR-021, NFR-022 | Restore the six-output public C# `Serving.Deconstruct` API and retain numeric validation. | The new consumer failed compilation before the fix. `bash scripts/test/csharp-models.sh` passed against the correction. | `8335282` |
| M12-T01, FR-032, NFR-002 | Account for nutrition reference units, request keys, GTINs, map allocations, and nested extension values in the cache estimate. | The reference-unit regression reproduced the pre-fix eviction failure. `cargo test --locked -p openfood-core` passed 60 tests, including media, units, extensions and removed-provider invalidation. Strict targeted Clippy passed. | `f98afb7` |
| M12-T01, FR-010, NFR-021 | Delegate Python provenance timestamp validation to the shared Rust parser and retain accepted input text. | The installed-wheel model test reproduced four mismatches before the fix. The newly built wheel passed all 10 model tests including retrieved and updated timestamps. | `7d10432` |
| M12-T01, FR-005, NFR-002, NFR-021, NFR-026 | Retain Python callbacks through live continuations and release ownership from terminal results. | Keeping a completed terminal future alive reproduced retention before the fix. `bash scripts/test/python.sh --providers` passed 36 installed tests and three native provider tests. The two lifetime cases ran 200 times in total without a failure. | `7ddcc03` |
| M12-T01, NFR-026 | Refresh the separate fuzz lockfile after updating the cache dependency graph. | `OPENFOOD_FUZZ_SECONDS=15 bash scripts/test/release-fuzz.sh` completed all four targets for 92,623 executions with zero crashes on the updated lockfile. `cargo +nightly miri test --locked -p openfood-types -p openfood-provider-native` passed 34 tests. Five dynamic-library tests ran separately under the native coverage harness. | `12e0c72` |
| M12-T01, NFR-018, NFR-025 | Bundle the locked dependency license, copyright and notice texts, including vendored code and pinned upstream fallbacks, in the four notice copies. | `bash scripts/test/third-party-notices.sh` passed and rejected an inventory-only notice. The release verifier compares the notice bytes inside each shipped host archive. | `822b29f`, `4f2fd48` |
| M12-T01, NFR-018, NFR-025, NFR-026 | Move the three yanked serde packages in the workspace and fuzz locks to 1.0.230 and regenerate the notices. | December 9, 2026 `cargo audit --deny warnings` passed after refreshing RustSec to 1,630 advisories. `cargo-deny --locked check` passed under the unchanged policy. Rust 1.91 workspace, all-target, all-feature and selected Wasm checks passed. | `ee39dfb` |
| M12-T01, NFR-019, NFR-026 | Validate NuGet RID, binary format, architecture, and native headers. Map private source roots in portable PDBs and pass a single restore property to MSBuild. | `bash scripts/test/dotnet-packages.sh` rejected empty, malformed, truncated and wrong-RID inputs. Four clean packaged-consumer configurations ran without MSB1008. | `abf6f7e` |
| M12-T01, NFR-019, NFR-026 | Check embedded package versions and notice bytes, and include the six Cargo source archives in the release checksum manifest. | `bash scripts/test/rust-packages.sh` passed all six archives and an offline consumer. The candidate regression rejects a missing Cargo archive, stale embedded metadata and a missing notice. | `63bc263` |
| M12-T01, NFR-019, NFR-027 | Preserve Rust remapping for checkout paths with spaces and the supplied Python command for the benchmark. | `bash scripts/test/release-portability.sh` tested real `rustc` with a spaced checkout path, existing flags and the explicit Python resolver. | `08c51b5` |
| M12-T01, NFR-026 | Exercise the native provider wrappers and the browser bridge, batch, registry, and diagnostics paths in real fixtures. | Both native provider configuration wrappers and all five dynamic-library tests passed. `bash scripts/test/javascript-browser.sh` passed in Chromium and Firefox. The browser diagnostics scope rose from 41/54 to 44/54 covered lines. | `5b9eaf4`, `c23bf58`, `72b6bc0` |
| M12-T01, NFR-026 | Correct the four existing coverage commands for complete inventories, omitted files, generated code, UTF-16 trace aggregation, source-line deduplication, provider wrappers, fixture and tool overrides, and subset status. | All 11 native Rust scopes, four foreign-harness Rust bridges and six host SDKs passed the committed commands. The full native command honored a relative `DART` wrapper. The regression suite includes missing sources, invalid overrides and threshold failures. | `636a602` |
| M12-T01, NFR-026 | Measure Rust Wasm directly using browser fixtures, the locked `minicov` runtime, `wasm-bindgen`, and the Rust toolchain's LLVM readers. | The committed Wasm command passed all seven scopes, including the browser transport, JavaScript and Dart bridges, browser diagnostics, and shared and individual Web providers. All 12 report regressions passed. | `4b96d39` |
| M12-T01, NFR-026 | Terminate the Chromium process group and retry profile removal on a late child write. | The final sweep reproduced `ENOTEMPTY` during profile cleanup. The late-write regression and all 13 report tests passed with the fix. Both stock browser coverage commands passed again. | `89bea44` |

The targeted local sweep passed on the corrected Linux candidate. The
[release validation report](docs/release-validation.md) records every
coverage denominator and actual command result. The compatibility suite
passed in all seven ecosystems. The Linux v0.1.0 artifact verifier checked
33 staged files, including all six Cargo archives, and all 33 SHA-256 hashes
matched. The 24 bundled notices were exact and the path scan covered 27
packaged binaries and the managed portable PDBs. The C#, Swift and JVM
package consumers passed against the exact stage. Dart archive consumers
passed on native, standalone AOT and Web. The three staged Python wheels
passed 36 tests on CPython 3.10. The full benchmark passed with an explicit
Python wrapper. Its 2,000-request churn workload stayed at 49,596 KiB RSS.

### M12 external platform preparation

`85adc3880d69aed30459f9a8ded1c371ebcc4d6a` is the unchanged accepted SDK
baseline on `origin/implementation/mvp`. This checkpoint prepares validation
and package evidence under M12-T01, NFR-005–007, NFR-017–019, and NFR-025–034.
It does not certify the external platform matrix. The
[platform matrix and execution plan](docs/m12-platform-validation.md) records
declared runtime floors, unresolved scope, budget bounds and maintainer actions.

| Preparation | Actual local evidence | Commit |
| --- | --- | --- |
| Standard Linux ARM64, Windows x64/ARM64 and native Intel Mac batches | Local installed Dart, npm, minimum CPython, Maven and NuGet suites, six compatibility selections, the portable Linux benchmark and the native release verifier path passed. Standard runner YAML passed actionlint. | `5d5b7d5`, `9a22f99`, `ffc59f5` |
| Personal M2 desktop, iOS simulator and Safari batches | Manual Codemagic YAML and shell checks, Safari WebDriver regressions and Chromium/Firefox launcher smoke passed. Flutter fixture analyzed against the extracted accepted Pub archive. Apple runtime execution is pending. | `7f54b60`, `8b471a8` |
| Portable archive integrity and build provenance | `python3 scripts/test/m12-evidence-test.py` passed four tests for payload changes, missing files, symlinks, wrong revisions, manifest integrity and host-independent ordering. | `2db92c5` |
| Android AAR and APK handoff | `bash scripts/test/m12-android-stage.sh` built the three AARs and all five APKs. `--verify` passed metadata, signature and alignment checks, including 53 ELF libraries. All four `jvm-android.sh --run-only` scopes passed on Android API 36 x86_64 with 4 KiB pages. No physical device was connected. | `7721d3e` |
| Browser staging | `m12-browser-staging.sh` used the exact locally verified npm and Pub archives and compiled the Dart Web consumer. Two settings regressions passed. No live upstream requests were made. | `54b967d` |
| Pinned patched .NET bootstrap | The Windows ARM64 and both macOS .NET 10.0.405 downloads responded successfully to HEAD and their pinned SHA-512 digests matched Microsoft release metadata. Actionlint and Bash validation passed. | `4ce462e` |

The macOS desktop bootstrap follow-up pins PyYAML 6.0.3 for the Dart package
registry. The previously missing import failed in a clean CPython 3.10
environment. With the shared bootstrap dependency list, `pip check` and
`bash scripts/test/dart-packages.sh --archives <verified archives>` passed
on Linux for core-only, OFF-only, USDA-only, and combined installs, plus
the standalone Dart AOT bundle. Both macOS CPython 3.10 wheels matched the
published hashes. The GitHub Intel and Codemagic M2 desktop declarations
both use the corrected bootstrap. Their hosted execution remains pending.

No hosted validation ran during preparation. The verified runner catalog and
rates support a modeled ceiling of USD 7.530 in GitHub included compute and
480 free Codemagic M2 minutes with one capped retry per batch. The account's
exact GitHub balance still needs verification with its owner before dispatch.

### M12 Linux ARM64 external validation, attempt 1

**Failed during toolchain setup on December 10, 2026.** The authenticated
GitHub billing dashboard confirmed sufficient included compute and Actions
storage and the account-level USD 0 Actions budget showed **Usage blocked**.
The remote ref and registered manual workflow matched the approved batch.
[Run 48452887514](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48452887514)
used `binding-poc-native.yml`, `implementation/mvp`, `suite=dart`,
`ubuntu-24.04-arm`, and a 35-minute job timeout. The workflow ran at
`dc96e0b2a3258445aa708a24259d9506eb2f1366`, descended from the accepted
production baseline `85adc3880d69aed30459f9a8ded1c371ebcc4d6a`.

- Checkout, revision and runner checks, and Node 22.0.0, CPython 3.10.22,
  .NET SDK 10.0.405, Java 17.0.19 and Dart 3.10.0 setup passed. The Intel
  macOS job was skipped.
- `scripts/test/m12-standard-tools.sh` passed `--component rustfmt clippy`
  to `rustup toolchain install`. Rustup parsed `clippy` as another toolchain
  argument and exited 1. The unchanged command reproduced the same error
  locally. `rustup toolchain install 1.96.0 --profile minimal --component
  rustfmt,clippy --no-self-update` passed locally and both Clippy and rustfmt
  reported versions with Rust 1.96.0. The correction was verified in attempt 2.
- Package consumer tests, semantic compatibility, benchmarks and evidence
  upload were skipped. GitHub listed zero artifacts, so no package checksum
  or provenance manifest was available. The downloaded diagnostic logs and
  run metadata were checked against a local SHA-256 manifest.
- GitHub recorded 1 minute 22 seconds on the ARM64 runner and 1 minute
  31 seconds for the full run. Under published rounding, the runner time
  corresponds to 2 minutes and an estimated USD 0.01 of included compute.
  The run timing API returned no nonzero billable duration for the job.
  [Run usage](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48452887514/usage) ·
  [GitHub Actions runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing)

### M12 Linux ARM64 external validation, attempt 2

**Failed before consumer tests on December 10, 2026.** The authenticated
GitHub billing dashboard again showed sufficient included compute and
artifact storage. The account-level Actions budget was USD 0 with
**Usage blocked**. The branch and remote workflow contents were checked
before the single authorized dispatch.
[Run 48455152772](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48455152772)
used `binding-poc-native.yml`, `implementation/mvp`, `suite=dart`,
`ubuntu-24.04-arm`, and a 35-minute job timeout at validation revision
`f875333b0c9cc903a0ea8d583eca934ce19640ec`. The SDK sources and dependency
lock matched accepted baseline `85adc3880d69aed30459f9a8ded1c371ebcc4d6a`.

- Commit `f875333` fixed the three malformed Rustup commands in the shared
  standard-runner bootstrap and the production Rust and release-candidate
  workflows. The shared Apple bootstrap used valid syntax. A fresh Rustup
  environment reproduced the original error and verified all three corrected
  invocations, Rust 1.96.0, Clippy, rustfmt and the WASM target. Bash syntax
  checks, `bash scripts/test/m12-native-platform-test.sh`, actionlint 1.7.12,
  manual trigger checks, and the commit diff checks passed locally.
- Checkout, revision and ARM64 runner checks, Node, CPython, .NET, Java,
  Dart, and the full shared toolchain bootstrap passed on GitHub, including
  installation of `wasm-bindgen-cli` 0.2.130. The Intel macOS job was skipped.
- `bash scripts/test/m12-native.sh target/m12-evidence/native "$M12_CANDIDATE"`
  exited 1 because the script calls `mkdir` for the new stage and the fresh
  checkout has no `target/m12-evidence` parent. A fresh local clone of the
  exact revision reproduced the error. Creating the parent locally let the
  unmodified script create the stage and both subdirectories and reach the
  first runtime check. An existing stage was still rejected. The shared
  native workflow uses this stage path for its Windows jobs as well.
- The Rust MSRV build, package builds, installed consumer checks, fixture
  compatibility, and benchmarks were never reached. Evidence upload was
  skipped and GitHub listed zero artifacts. No release artifact checksums
  or provenance could be verified. The downloaded run metadata and logs and
  local reproduction logs passed verification against a local SHA-256
  diagnostic manifest.
- GitHub recorded 3 minutes 25 seconds of ARM64 job time and 3 minutes
  32 seconds for the full run. The job time corresponds to 4 rounded
  minutes and an estimated USD 0.02 of included compute at the standard
  rate. The run timing API reported zero billable duration.
  [Run usage](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48455152772/usage) ·
  [GitHub Actions runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing)

### M12 Linux ARM64 external validation, attempt 3

**Failed in the installed Python diagnostics fixture on December 10, 2026.**
[Run 48462838410](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48462838410)
used `binding-poc-native.yml`, `implementation/mvp`, `suite=dart`,
`ubuntu-24.04-arm`, and a 35-minute timeout at validation revision
`14e80dfe1d84fb5d824e13f9b23a4269225e6a11`. The SDK sources and dependency
lock matched accepted baseline `85adc3880d69aed30459f9a8ded1c371ebcc4d6a`.

- Commits `9027e88` and `14e80df` create missing output parents and reject
  existing stages. The native, Apple, Android, browser, packaging, and
  evidence paths were reviewed. The Dart archive registry, browser staging,
  compatibility runner, and benchmarks resolve dependencies in temporary
  consumers. Previously Dart 3.10 rewrote the SDK's development lockfile
  and prevented evidence sealing. Flutter Android fetches missing
  dependencies while enforcing its checked-in lockfile.
- The stage regression covered missing and existing parents, existing
  stages, and paths containing spaces. Native platform mapping, four
  evidence tests, two browser settings tests, cold-cache browser staging,
  and the cold-cache Android ARM64 APK build passed. Bash syntax checks,
  actionlint 1.7.12, manual-trigger and timeout checks, `git diff --check`,
  and Gitleaks passed. Independent review reproduced the Dart lockfile
  and cold-cache failures.
- A fresh Ubuntu 24.04 x86_64 clone at the dispatched revision began
  without an SDK build directory, untracked files, or project artifacts.
  `m12-standard-tools.sh` and the full `m12-native.sh` passed at the pinned
  runtime versions. All six installed consumer suites, Rust 1.91 checks,
  six compatibility paths, benchmarks, 30 release files, and SHA-256 and
  provenance checks for 40 staged files passed. The bare image initially
  lacked `jq`. The completed cold run included `jq` and GNU `time`, both
  listed for the GitHub ARM64 image. The validation checkout stayed clean.
  [GitHub runner image inventory](https://github.com/actions/runner-images/blob/ubuntu24-arm64/20261207.207/images/ubuntu/Ubuntu2404-Arm64-Readme.md)
- The fixes and prior ledger commit `993c080` were fast-forwarded together.
  `git ls-remote` and local tracking verified the exact revision. Before
  dispatch the GitHub billing dashboard confirmed sufficient included
  compute and artifact storage and the account-level USD 0 Actions
  budget showed **Usage blocked**. The workflow was manual-only with a
  one-day evidence retention period. The Intel macOS job was skipped.
- Hosted toolchain setup, Rust MSRV and archive consumers, four Dart
  archive configurations and standalone AOT, three Python ARM64 wheel
  builds, and four Python install configurations passed. The full Python
  suite ran 36 tests. The diagnostics subprocess in
  `test_diagnostics_respect_each_clients_level_and_redact_request_values`
  aborted with `SIGABRT`, leaving 35 passing tests and one error.
  JavaScript, JVM, NuGet, cross-SDK compatibility, and benchmarks were
  never reached.
- The same subprocess from the installed x86_64 wheel on CPython 3.10.22
  failed 63 times in 1,200 local runs. A native stack captured in GDB
  traced the abort from a Tokio worker through PyO3's `set_result` and
  `call_soon_threadsafe`, the asyncio socket wakeup, and CPython's
  `PyEval_RestoreThread`. The worker attempted to reacquire the GIL during
  interpreter finalization. CPython exited the worker through `pthread_exit`
  and glibc aborted during unwind. This shutdown race reproduces locally
  and blocks release validation.
  [CPython 3.10 finalization behavior](https://docs.python.org/3.10/c-api/init.html#c.PyEval_RestoreThread)
- Evidence upload was skipped and GitHub listed zero artifacts. GitHub
  run metadata, diagnostic logs and the local reproducers were retained
  and their SHA-256 checks passed. Hosted package checksums and provenance
  remain unverified. GitHub recorded 9 minutes 25 seconds of ARM64 job time
  and 9 minutes 32 seconds for the full run. The job corresponds to 10
  rounded minutes and an estimated USD 0.05 of included compute at the
  standard rate. The timing API reported zero billable duration.
  [Run usage](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48462838410/usage) ·
  [GitHub Actions runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing)

### M12 Python shutdown correction and revised candidate

The locally accepted production candidate is
`77a7600cec7d1f25d44202164699ccc48d418bbe` for M12-T01, FR-005,
NFR-021, and NFR-025–027. The earlier Linux ARM64 attempts and the broad
Linux evidence above describe the historical production baseline. This
turn verified the changed Python paths and the shared dependency and
provenance checks on Linux x86_64.

- The installed historical CPython 3.10.22 wheel failed 26 of 500 repeated
  diagnostics subprocesses. The GDB trace identified a PyO3 completion
  worker still in the asyncio socket wakeup when CPython began finalizing.
  CPython attempted to exit that worker and glibc aborted during unwind.
  The exit-hook regression also caught a late completion on the old wheel.
- Python's exit hook closes native admission, cancels pending Tokio
  operations, and drains the tasks capable of invoking Python. It releases
  the GIL while joining a separate completion pool before interpreter
  finalization. The process ownership check prevents a forked child from
  locking or joining its parent's runtime. A controlled native DNS probe
  verified that a stalled resolver cannot prevent Python exit after the
  client is closed. The probe intercepts a reserved `.invalid` name locally.
- The exact rebuilt wheels passed `test_shutdown.py --stress 6000 --jobs 8`
  on CPython 3.10.22 and `--stress 600 --jobs 4` on CPython 3.15.3 with zero
  crashes, hangs, or test failures. The cases cover diagnostics, pending
  work, explicit cancellation, repeated destruction, a blocked completion
  wakeup, and fork. `tests/integration/python-shutdown/blocked_resolver.py`
  passed on both versions after reproducing the exit delay with the
  preliminary drain implementation.
- `scripts/test/m12-installed.py python` passed all four offline install
  configurations, 37 Python tests, and five native provider ABI tests on
  each version. `bash scripts/test/compatibility.sh python` passed on both.
  The committed coverage scripts with the `python` selection passed at
  533/574 Rust bridge lines (92.86%) and 1265/1315 host SDK statements
  (96.20%), including both provider wrappers. Both thresholds are 80%.
- The Rust 1.91 locked workspace all-targets and all-features check,
  strict Python bridge Clippy, and Rust formatting passed. `cargo audit
  --deny warnings` refreshed the advisory database and passed.
  `cargo-deny --locked check` passed advisories, bans, licenses, and sources.
  The four notice copies matched the lockfile. All six wheels verified
  against their version, platform and ABI tags, license and notice contents,
  and SHA-256 manifest.
- The native GitHub workflow and shared Apple entry point pin the revised
  production SHA. The M12 evidence recorder checks the expected validation
  revision and rejects a candidate with differing SDK sources, lockfile,
  or licenses. The six provenance regressions and actionlint passed.
  Earlier hosted checks remain recorded against their original SHAs.

### M12 Linux ARM64 external validation, attempt 4

On 2026-12-10 the single authorized manual run used `binding-poc-native.yml`,
`implementation/mvp`, `suite=dart`, and `ubuntu-24.04-arm` with a
35-minute limit. The production candidate was
`77a7600cec7d1f25d44202164699ccc48d418bbe` and the validation revision was
`ddbd949516bbcf99a68fe0de83399d7db4f679a2`. GitHub confirmed the revision
and ARM64 job. The Intel macOS job was skipped.
[GitHub Actions run 48514471366](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48514471366)

- Independent review found no lifecycle, fork-safety, or API blocker.
  The affected gates were rerun before the fast-forward push. The six
  rebuilt Linux x86_64 wheels matched the sealed archives member for
  member. The installed shutdown stress passed 6,000/6,000 on CPython
  3.10.22 and 600/600 on 3.15.3. The installed Python and compatibility
  suites, blocked-resolver probe, Rust 1.91 workspace check, Clippy,
  refreshed Cargo audit, cargo-deny, and notice checks passed. Python
  coverage remained 92.86% for the bridge and 96.20% for the host SDK.
  The six provenance tests, actionlint, and Gitleaks passed. Local and
  remote SHAs matched before dispatch. Unchanged non-Python paths retain
  their earlier local supporting evidence.
- On ARM64, toolchain setup, Rust 1.91 MSRV and Cargo archive consumers,
  four Dart package configurations and standalone AOT, and the installed
  Python, JavaScript, and JVM suites passed. CPython 3.10.22 passed all
  37 tests, including the original diagnostics case and all six cases in
  `test_installed_wheel_shutdown`, plus five provider ABI tests. Node
  passed nine tests and three installed provider fixtures. The Kotlin and
  Java clients, all three independent Maven provider layouts, and five
  JVM provider ABI tests passed.
- All three NuGet packages built. The first negative pack test correctly
  rejected missing native assets, but `scripts/test/dotnet-packages.sh`
  called `rg` to match the expected error. The ARM64 runner lacked `rg`
  and the bootstrap did not install it. The committed script reproduced
  the same exit and diagnostics locally on .NET 10.0.404 with a filtered
  `PATH` lacking `rg`. Providing GNU `grep` as `rg` for a diagnostic
  control passed all seven rejection cases, the valid pack, all four
  Rust-free installs, and five native provider ABI tests. The script
  already uses `grep` elsewhere, so `grep -Fq` can preserve the guard
  without that extra tool dependency. No executable files changed in
  this validation turn.
- The failure preceded NuGet consumer validation, release package
  verification, cross-SDK compatibility, platform benchmarks, and evidence
  sealing. GitHub skipped the upload and listed zero artifacts, leaving
  hosted package checksums and package provenance pending. Downloaded
  run and job metadata verified the workflow, branch, revision, and
  runner. Local SHA-256 checks passed for the retained metadata and logs.
- Preflight confirmed sufficient included compute and storage and the
  USD 0 Actions budget with usage blocking enabled. The ARM64 job ran
  for 17 minutes 11 seconds and the full run took 17 minutes 18 seconds.
  The job rounds to 18 minutes, an estimated USD 0.090 of included
  compute at the standard ARM64 rate. GitHub reported zero billable
  duration and the run used zero artifact storage. The single authorized
  attempt is exhausted.
  [Run usage](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48514471366/usage) ·
  [GitHub Actions runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing)

### M12 Linux ARM64 external validation, attempt 5

The December 11, 2026 Linux ARM64 batch passed for M12-T01. The manual
run selected `binding-poc-native.yml`, `implementation/mvp`, `suite=dart`,
and `ubuntu-24.04-arm` with a 35-minute cap. The production candidate was
`77a7600cec7d1f25d44202164699ccc48d418bbe` and the validation revision was
`02b288e8933dbf6d02364d82615155a63f81f3b4`. The private branch was
fast-forwarded with the attempt 4 ledger and verified at that exact SHA.
GitHub matched the revision and ran only the native ARM64 job.
[GitHub Actions run 48701195878](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48701195878)

- The NuGet guard now uses `grep -Fq`. The M12 script review also removed
  ripgrep from Android and JavaScript validation. The native bootstrap
  checks system tools before building and verifies the installed language
  tooling. The Apple desktop bootstrap supplies `jq` for the benchmark.
  Android and browser staging check their required commands before
  assembling artifacts. Production sources, licenses and Cargo.lock
  match the accepted candidate.
- A clean Ubuntu 24.04 x86_64 container with no ripgrep, project caches,
  untracked files or target directory ran `m12-standard-tools.sh` and the
  complete committed `m12-native.sh`. All seven NuGet rejection cases,
  four Rust-free installations, five provider ABI tests, six compatibility
  paths, benchmarks, 30 package checksums and 40 staged payload checksums
  passed. The installed Python shutdown regression passed. The missing
  tool, stage creation and platform mapping shell tests and six provenance
  regressions passed. Chromium and Firefox installed package checks,
  browser staging settings tests, and verification of 53 staged Android
  ELF libraries passed locally. The ADB parser was checked with a simulated
  CRLF response. actionlint 1.7.12, Gitleaks, diff hygiene and all manual
  trigger and timeout checks passed.
- On ARM64, Rust 1.91 MSRV and Cargo archive consumers, Dart's four
  installed configurations and standalone AOT, the Python, JavaScript,
  JVM and NuGet consumer suites, and six compatibility paths passed.
  CPython 3.10.22 passed all 37 tests including the six installed-wheel
  shutdown cases, plus five native provider ABI tests. The seven NuGet
  rejections, valid pack, four Rust-free installs and five native provider
  ABI tests passed. The benchmark captured core loopback HTTPS, RSS and
  percentile results and all six non-Swift binding or WASM rows.
- The downloaded provenance recorded .NET SDK 11.0.100 for the hosted
  `net10.0` consumers. Setup installed SDK 10.0.405 and runtime 10.0.16
  into the runner's shared .NET directory. Without `global.json`, the
  CLI selects the highest installed SDK. The clean Ubuntu preflight used
  SDK 10.0.405. A native ARM64 run with the exact 10.0.405 build SDK remains
  unverified. Use an isolated .NET install when that exact evidence is needed,
  so temporary consumers outside the checkout resolve the same SDK.
  [Microsoft .NET version selection](https://learn.microsoft.com/en-us/dotnet/core/versions/selection)
- Downloaded private artifact `16482149304` was 30,931,088 bytes. Its ZIP
  SHA-256 matched both the API manifest and the upload log
  (`3b90039ae77ba62004a97d71b7e55f3a5d65a080668b138c0a02b0bec5300dcb`).
  The nested package manifest verified 30 artifacts. The revision-bound
  provenance and manifest verified 40 payload files, including nine test
  and benchmark logs. The package check confirmed the versions, third-party
  notices, all three `manylinux_2_34_aarch64` wheel tags and 15 ARM64 ELF
  binaries across the five native binding ecosystems. Logs and metadata
  were retained with local checksums. Hosted evidence retention is one day.
  [Private workflow artifact](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48701195878/artifacts/16482149304)
- The USD 0 Actions budget showed usage blocking and the included compute
  and storage covered the batch. GitHub recorded 30 minutes 50 seconds of
  runner time and 30 minutes 57 seconds for the entire run. The runner time
  rounds to 31 minutes, an estimated USD 0.155 of included compute at the
  standard rate. GitHub reported zero billable duration.
  [Run usage](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48701195878/usage) ·
  [GitHub Actions runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing)

### M12 Windows x64 external validation, attempt 1

The December 11, 2026 manual `binding-poc-native.yml` run used
`implementation/mvp`, `suite=windows-jvm`, and standard `windows-2025` with
a 40-minute job limit. The validation revision was
`1cb0510fe3015ac9c48ca26349b73604c5e0b5cc` and the accepted production
candidate was `77a7600cec7d1f25d44202164699ccc48d418bbe`. The private
branch was fast-forwarded from `02b288e` with the Linux ARM64 result and
three infrastructure commits. GitHub matched the revision and ran only
the Windows native job. M12-T01 Windows x64 remains open.
[GitHub Actions run 48751922174](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48751922174)

- The M12 runner installs .NET SDK 10.0.405 in a dedicated directory,
  verifies Microsoft's archive SHA-512, uses its absolute executable, and
  checks the selected version in the bootstrap, packager, NuGet consumers,
  compatibility fixture, and benchmark. The final Linux x86_64 preflight
  passed the full native suite with that SDK, 30 package checksums, and
  provenance for 40 payloads. The Windows x64 archive matched its pinned
  checksum and contained x64 PE binaries. A local NuGet guard probe
  accepted an x64 PE for `win-x64` and rejected it for `win-arm64`.
- Independent review and the preflight covered Windows checkout LF bytes,
  long Git paths, MSVC linking, CRLF handling, encoded Rust flags, JVM
  classpath conversion, and Rust-free consumers using the Git Bash runtime
  DLLs in place. The Windows classpath regression failed on the prior
  packager and passed on the correction. Stage, tool and SDK selection,
  platform mapping, six provenance tests, actionlint 1.7.12, Gitleaks,
  and manual workflow and timeout checks passed. Production files and
  Cargo.lock match the candidate.
- Windows Server 2025 x64 build 26100 selected SDK 10.0.405 in the install,
  bootstrap, native suite, and NuGet packager. Rust 1.91 workspace and
  Cargo archive consumers passed. Dart passed four installed configurations
  and standalone AOT. CPython 3.10.11 passed all 37 tests, including its
  applicable shutdown cases, and four Windows provider ABI tests. Node
  passed nine tests and three installed provider fixtures. Kotlin, Java,
  three Maven provider configurations, and four Windows provider ABI tests
  passed.
- GitHub's check annotation confirmed the 40-minute execution limit.
  Setup used 8m 36s before the native suite, including 6m 11s compiling
  the Wasm CLI. Rust MSRV and archive validation used a further 6m 37s.
  The JVM phase after installed npm took 9m 41s, including 3m 21s for the
  release bridge and 3m 54s for the separate binding generator build.
  Cancellation came 28 seconds after the JVM checks ended, during the
  C# Rust bridge compilation. The NuGet consumers, cross-SDK fixture,
  benchmarks and package sealing remain unverified on Windows x64.
  The logs establish a cumulative build-time limit on this runner.
  A separately authorized follow-up should budget Windows package and
  downstream checks in bounded stages at one revision, and reuse verified
  tools and build outputs wherever the checks permit it.
- Artifact upload was skipped and GitHub returned zero artifacts. Run,
  job, annotations and logs were downloaded, verified against the expected
  workflow and SHA, and sealed with local SHA-256 checks. Windows package
  integrity and provenance remain pending. The Windows job ran 40m 16s
  including cleanup, which rounds to 41 minutes and an estimated USD 0.410
  of included compute at the standard rate. The full run took 40m 21s.
  GitHub reported zero billable duration and zero artifact storage for the
  run. The included allowance and USD 0 budget with hard usage blocking
  were confirmed before dispatch. This was the only authorized attempt.
  [Run usage](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48751922174/usage) ·
  [GitHub Actions runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing)

### M12 Windows x64 external validation, attempt 2

The December 11, 2026 `binding-poc-native.yml` manual run passed the
M12-T01 native batch on standard `windows-2025`, Windows Server 2025 build
26100 x64. It used `implementation/mvp`, `suite=windows-jvm`, validation
revision `01dd7268f699c715df352a15984a918a6df7614c`, and the unchanged
production candidate `77a7600cec7d1f25d44202164699ccc48d418bbe`. GitHub
recorded a single attempt and skipped the Intel macOS job. The Windows OS
floor and Windows ARM64 gates remain open.
[GitHub Actions run 48762596841](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48762596841)

- The infrastructure commit raised both Windows limits to 90 minutes and
  kept Linux ARM64 at 35 minutes. The independent review checked the
  checksum-pinned Windows wasm-bindgen executable and same-checkout
  binding generator reuse. The clean Ubuntu 24.04 x86_64 checkout passed
  the committed bootstrap, phase and diagnostics regressions, Windows
  classpath regression, exact .NET SDK selection, all six native paths,
  finalization and verification of 48 payloads. actionlint 1.7.12,
  Gitleaks and repository hygiene passed. All workflows kept their manual
  entry points. The private branch was fast-forwarded from `1cb0510` with
  the first attempt ledger and the infrastructure commit.
- Setup reached the native suite in 2m 25s from runner startup, compared
  with 8m 36s on the first attempt. The runner verified the upstream
  wasm-bindgen 0.2.130 archive checksum and selected the x64 executable.
  The native step was given 75 minutes and left 12 minutes for verification,
  upload and cleanup within the Windows budget. Architecture, Rust MSRV,
  Cargo, Dart packaging and tests, Python packaging and tests, npm
  packaging and tests, JVM packaging and tests, and NuGet packaging and
  tests each published a successful finish record. NuGet took 1m 08s to
  package and 52s to test. Compatibility took 4m 02s and benchmarks took
  15m 30s. Final verification and provenance took 3s and upload took 4s.
  The separately bounded diagnostics upload was skipped on success.
- Rust 1.91 workspace checks and six Cargo archives passed with an
  offline consumer. Dart 3.10.0 passed four consumer configurations and
  standalone AOT. CPython 3.10.11 passed 37 installed tests including the
  wheel shutdown regression. Node 22.0.0 passed nine tests and three
  independent provider configurations. Java 17 and Kotlin 2.2.21 passed
  typed and Maven provider consumers. Exact .NET SDK 10.0.405 passed seven
  native asset rejection cases and all four Rust-free NuGet consumer
  configurations. Each of the Python, JVM and NuGet runs passed all four
  provider ABI tests applicable to Windows. The shared Rust fixture and
  all five foreign compatibility runners passed. The Windows benchmark
  captured binary sizes, cache and controlled HTTPS workloads, six binding
  measurements and peak RSS of 29,388 KiB. This is a baseline from one
  runner. The GitHub log also reported that four pinned action versions
  targeting Node 20 ran on Node 24. The SDK consumer ran on Node 22.0.0.
- The 26,384,816-byte ZIP digest
  `b416f77926c4c7ef6d8e98cebc3aab262194d51632d9c7ee43a5faa1da113a66`
  matched the runner upload log. The local verification passed ZIP
  integrity, 48 evidence hashes, 30 package hashes, exact versions and
  notice inventories, three Windows wheel tags, 15 PE32+ x64 native
  binaries, and all 16 ordered phase timing pairs. Provenance identified
  the exact validation and production commits, the `win-x64` target,
  toolchains, and the accepted candidate's Cargo.lock SHA-256. The run
  metadata, logs, ZIP and local verification are retained outside Git
  under `target/m12-windows-x64-retry/`.
  [Private workflow artifact](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48762596841/artifacts/16517571414)
- Before dispatch, GitHub showed USD 4.79 of USD 18.00 included compute
  used and 0.1 GB of 2 GB artifact storage used. The USD 0 account Actions
  budget showed usage blocking. The job ran 54m 03s and the full run
  lasted 54m 08s. At 55 rounded minutes the job used an estimated USD 0.550
  of included compute. GitHub reported zero billable duration. The only
  authorized hosted attempt is complete.
  [Run usage](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48762596841/usage) ·
  [GitHub Actions runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing)

### M12 Windows ARM64 external validation, attempt 1

**Failed during isolated .NET SDK setup on December 11, 2026.** The manual
`binding-poc-native.yml` run used `implementation/mvp`, `suite=windows-arm`,
and standard `windows-11-arm` (provisioned as `windows-11-vs2026-arm64`,
Windows 11 Enterprise `10.0.26200`, image `20261207.238.1`) with a 90-minute
job limit. The validation revision was
`1430b8f0c0486dc96c5ac48a88fec59f9c3ec928` (`ci(m12): harden Windows ARM64
preflight, disk, and build reuse`) and the accepted production candidate
remained unchanged at `77a7600cec7d1f25d44202164699ccc48d418bbe`. GitHub
confirmed the revision, skipped `intel-macos`, and ran only the `native`
ARM64 job. Windows ARM64 validation remains open.
[GitHub Actions run 48865034175](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48865034175)

- Local preflight before push verified `1430b8f0c0486dc96c5ac48a88fec59f9c3ec928`
  with zero diff on guarded production paths, `bash -n`, `actionlint` 1.7.12,
  all seven M12 shell/Python regression suites, `release-portability.sh`,
  `gitleaks`, and `git diff --check`. Upstream asset checks confirmed HTTP 200
  and/or official manifest availability for `1.96.0-aarch64-pc-windows-msvc`,
  `1.91.0-aarch64-pc-windows-msvc`, `node-v22.0.0-win-arm64.zip`,
  `dotnet-sdk-10.0.405-win-arm64.zip` (matching pinned SHA-512),
  `microsoft-jdk-17.0.19-windows-aarch64.zip`, `dartsdk-windows-arm64-release.zip`,
  `maturin==1.10.2` (`win_arm64`), and `PyYAML==6.0.3` (`cp312-win_arm64`).
  CPython `3.10` has no official `win32-arm64` build in `actions/python-versions`,
  so CPython 3.10 Windows ARM64 remains open.
- On the runner, checkout, revision/runner verification (`windows-arm:Windows:ARM64`),
  Node `v22.0.0` (`arm64`, `npm 10.5.1`), CPython `3.12.10` (`arm64`), and
  CPython `3.11.9` (`arm64`, `python-3.11.9-win32-arm64.zip`) succeeded.
- `Install and select the isolated native .NET SDK` (`bash
  scripts/test/m12-github-dotnet.sh`) failed in `m12_install_dotnet` with
  `Missing M12 validation command: unzip`. Git for Windows `2.56.1.windows.2`
  on the `windows-11-vs2026-arm64` image does not ship `unzip` on Git Bash
  `PATH` (unlike `windows-2025` x64). `unzip` is also used by
  `scripts/test/m12-standard-tools.sh`, `scripts/test/jvm-packages.sh`, and
  `scripts/test/dotnet-packages.sh`. In addition, the runner image installs
  Visual Studio Enterprise 2026 under `C:\Program Files\Microsoft Visual
  Studio\18\Enterprise` with `LLVM 22.1.8` (`C:\msys64` is not on `PATH`).
  Setup of Java/Dart/release tools, all six SDK packaging and consumer runs,
  compatibility, benchmarks, and package sealing were skipped.
- `Stage bounded failure diagnostics` and `Retain private failure diagnostics
  briefly` uploaded diagnostic artifact `16563973471` (`544` bytes, ZIP SHA-256
  `8a53457622a398b6aa5a2c9e145e0ad3df8fb234ba2b34332d0ab01322c1cf31`), matching
  both GitHub API metadata and `M12-DIAGNOSTIC-SHA256SUMS` (`logs: []`, as
  no `m12-native.sh` phases started). Run metadata, logs, and diagnostics are
  retained under `target/m12-windows-arm64/hosted-evidence/` with verified
  `DOWNLOAD-SHA256SUMS`. Zero packages or provenance were produced.
  [Private failure diagnostic artifact](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48865034175/artifacts/16563973471)
- Pre-dispatch dashboard showed USD 5.74 of USD 18.00 included compute used
  (USD 12.26 remaining, resets in 21 days), 0.1 GB of 2 GB artifact storage
  used (~1.9 GB remaining), USD 0.00 billable usage, and a USD 0.00 account
  Actions budget with usage blocking enabled. Job `150265908636` ran 186s
  (4 rounded minutes, estimated USD 0.040 of included compute at USD 0.010/min);
  full run duration was 191s, and the timing API reported zero billable duration.
  Per policy, no automatic retry was executed.
  [Run usage](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48865034175/usage) ·
  [GitHub Actions runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing)

### M12 Windows ARM64 external validation, attempt 2

The December 11, 2026 `binding-poc-native.yml` manual run passed the
M12-T01 native batch on standard `windows-11-arm`, provisioned as
`windows-11-vs2026-arm64` (Windows 11 Enterprise `10.0.26200` ARM64,
image `20261207.238.1`). It used `implementation/mvp`, `suite=windows-arm`,
validation revision `a6f18deb8a849a5db94b9807d4ecaef0d93a4574`, and the
unchanged accepted production candidate
`77a7600cec7d1f25d44202164699ccc48d418bbe`. GitHub recorded a single attempt
and skipped the `intel-macos` job. CPython 3.10 Windows ARM64, the Windows
OS floor, and the desktop/server support decision remain open.
[GitHub Actions run 48867799941](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48867799941)

- Commit `a6f18de` replaced the `unzip` dependency across
  `scripts/test/m12-dotnet.sh`, `scripts/test/m12-standard-tools.sh`,
  `scripts/test/jvm-packages.sh`, and `scripts/test/dotnet-packages.sh` with
  a shared Python standard-library helper (`scripts/test/m12-zip.py` and
  `scripts/test/m12-zip.sh`), upgraded Windows ARM64 `vswhere` discovery for
  Visual Studio Enterprise 2026 (`18\Enterprise`) and LLVM/Clang, and
  passed independent read-only diff review plus all local M12 and no-`unzip`
  regression suites (`m12-zip-test.sh`, `m12-tools-test.sh`,
  `m12-dotnet-test.sh`, `m12-phases-test.sh`, `m12-native-platform-test.sh`,
  `m12-jvm-classpath-test.sh`, `m12-stage-test.sh`, `m12-evidence-test.py`,
  `release-portability.sh`, `actionlint` 1.7.12, `gitleaks`, and candidate
  invariance). Earlier commit `1430b8f` reused remapped `--release` targets in
  `scripts/test/release-benchmarks.sh` and reclaimed temporary compatibility
  and benchmark-TLS caches in `scripts/test/m12-native.sh`.
- Setup discovered `C:\Program Files\Microsoft Visual Studio\18\Enterprise`,
  verified `clang version 22.1.8` (`Target: aarch64-pc-windows-msvc`), and
  compiled `wasm-bindgen-cli 0.2.130` from locked sources. Runner disk `D:`
  remained at 2.4–5.3 GB used of 110 GB (`105` GB available at benchmark
  completion). The native validation step was given 69 minutes of the
  90-minute job budget and completed all 16 ordered phases with exit code 0:
  `architecture` (3s), `rust-msrv` (223s), `cargo` (126s), `dart-packaging`
  (208s), `dart` (39s), `python-packaging` (139s), `python` (102s),
  `javascript-packaging` (162s), `javascript` (8s), `jvm-packaging` (362s),
  `jvm` (97s), `dotnet-packaging` (49s), `dotnet` (52s), `compatibility`
  (231s), `benchmarks` (460s, down from 930s on x64 via release-target
  reuse), and `package-integrity` (1s), followed by provenance sealing.
- Native ARM64 verification passed across all six applicable ecosystems:
  `Rust 1.96.0 aarch64-pc-windows-msvc` (plus Rust 1.91 MSRV and six Cargo
  archives with an offline consumer), `Dart 3.10.0 windows_arm64` (four
  installed archive configurations and standalone AOT), `CPython 3.11.9
  arm64` (37 installed-wheel tests including `test_installed_wheel_shutdown`
  plus four Windows provider ABI tests), `Node v22.0.0 win32-arm64` (nine
  installed tests and three provider fixtures), `JVM 17 Kotlin 2.2.21
  win32-aarch64` with JNA `5.17.0` (typed Kotlin/Java clients, three Maven
  provider configurations, and four Windows provider ABI tests), and exact
  `dotnet 10.0.405 win-arm64` (seven NuGet asset guard rejections, four
  Rust-free NuGet consumer configurations, and four Windows provider ABI
  tests). All five foreign compatibility runners and the Rust compatibility
  contract passed (`Selected .NET SDK 10.0.405`). The benchmark captured
  native ARM64 DLL/WASM sizes, cache/HTTPS workloads, peak RSS of 42,396
  KiB, and all six non-Swift bindings (`csharp_c_abi` p50 `234.80` us,
  `js_wasm_v8` p50 `359.40` us, `node_napi` p50 `532.20` us, `dart_frb` p50
  `734.00` us, `python_pyo3` p50 `772.90` us, `kotlin_jvm_jna` p50 `858.10`
  us).
- Private artifact `16569632438` (`m12-windows-arm-a6f18deb8a849a5db94b9807d4ecaef0d93a4574`,
  24,978,893 bytes) matched both the GitHub API SHA-256 digest and the
  runner upload log (`b8ed5bf311e7e0a79b4b690e2197c451d23fe69b953b88e27f28108c84b44250`).
  Retrieved verification passed ZIP integrity, 48 staged payload hashes,
  30 package hashes (`SHA256SUMS.txt`), version/notice checks, all three
  `win_arm64` wheel tags (`cp311-cp311-win_arm64` and `py3-none-win_arm64`),
  and PE32+ **ARM64 (`0xAA64`)** header verification across all 15 native
  DLL/N-API binaries (3 per native binding ecosystem; zero `0x8664` binaries).
  Run metadata, job log (`469` KB), ZIP, and sealed `DOWNLOAD-SHA256SUMS` are
  retained outside Git under `target/m12-windows-arm64-attempt2/`.
  [Private workflow artifact](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48867799941/artifacts/16569632438)
- Before attempt 2, remaining included compute was ~USD 12.22 of USD 18.00
  (USD 12.26 confirmed before attempt 1 minus USD 0.040 from run
  `48865034175`), with ~1.9 GB artifact storage available, USD 0.00 billable
  usage, and USD 0.00 account Actions budget with usage blocking enabled.
  Job `150275765112` ran 2,786s (46m 26s; full run 2,791s). At 47 rounded
  minutes, the run used an estimated USD 0.470 of included compute at the
  standard Windows rate; the timing API reported zero billable duration. The
  authorized Windows ARM64 validation is complete.
  [Run usage](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/48867799941/usage) ·
  [GitHub Actions runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing)

### M12 Intel macOS external validation, attempt 1

**Failed in `swift-ios` (`xcodebuild` exit 65) on December 13, 2026.** The
manual `binding-poc-native.yml` run used `implementation/mvp`, `suite=swift`,
and standard `macos-15-intel` (macOS `15.8.3` build `24H241`, image
`macos-15` `20261207.0896.2`, `Xcode 16.4` `16F6`, Apple Swift `6.1.2`,
`102` GiB free on `/System/Volumes/Data`) with an authorized 90-minute job
limit (80-minute validation step). The validation revision was
`bff0c2ba04e08123039b5bed01f008f205601312` and the unchanged production
candidate was `77a7600cec7d1f25d44202164699ccc48d418bbe`. GitHub skipped the
`native` job and ran only `intel-macos`. Native Intel macOS validation remains
open; no automatic retry was performed.
[GitHub Actions run 49124152564](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/49124152564)

- Commit `06761ec` fixed macOS Bash 3.2 empty-array crashes (`swift-packages.sh`,
  `jvm.sh`), LibreSSL `-addext` compatibility (`tests/compatibility/server.py`),
  Darwin PyO3 benchmark linking (`release-benchmarks.sh`), SDK-bounded iOS
  simulator selection (`experiments/ios-simulator/discover.py`), SHA-256-verified
  prebuilt macOS `wasm-bindgen 0.2.130`, cached Python `3.10`, Rosetta
  rejection, cross-target disk cleanup (`OPENFOOD_SWIFT_CLEAN_TARGETS=1`),
  `COPYFILE_DISABLE=1`, `--apple-desktop` 33-artifact verification, Mach-O
  `lipo` checks, phase timings, and bounded failure diagnostics, passing
  independent read-only review and all local regressions (`m12-apple-test.sh`).
  Commit `bff0c2b` raised the `intel-macos` job limit to 90 minutes (80-minute
  validation step) after maintainer confirmation.
- Native Intel setup (`macOS:X64:x86_64`, `proc_translated != 1`) completed in
  2m 36s with verified toolchains: `Rust 1.96.0` (+ `1.91.0`), `Xcode 16.4` /
  `Apple Swift 6.1.2` (`x86_64-apple-macosx15.0`), `Node v22.0.0`, `Dart 3.10.0`
  (`macos_x64`), `wasm-bindgen 0.2.130`, `Python 3.10.22`, `Temurin JDK
  17.0.21.1+2`, and exact `.NET SDK 10.0.405`.
- Five phases passed before `swift-ios`: `cargo` (157s), `rust-msrv` (215s),
  `notices` (4s), `swift-packaging` (1,338s / 22m 18s — all 5 Apple release
  slices and 3 XCFramework tarballs), and `swift` (328s / 5m 28s — all four
  Rust-free native Intel SwiftPM consumers `core`, `off`, `usda`, `both` plus
  5/5 native provider ABI tests passed).
- In `swift-ios` (496s / 8m 16s, exit 65), `discover.py` cleanly selected and
  booted `iPhone 16e / com.apple.CoreSimulator.SimRuntime.iOS-18-5` (4m 25s
  boot), then `scripts/test/m12-swift-ios.sh:122` failed in Xcode 16.4 with:
  `xcodebuild: error: The workspace named "core" does not contain a scheme named "OpenFoodSimulatorFixture".`
  Because `m12-swift-ios.sh` runs `xcodebuild -scheme OpenFoodSimulatorFixture`
  directly in a bare generated SwiftPM directory (`core/`) without a shared
  `.swiftpm/xcode/xcshareddata/xcschemes/*.xcscheme` or Xcode project wrapper,
  Xcode 16.4 did not expose a scheme named `OpenFoodSimulatorFixture` for the
  iOS Simulator destination. `dotnet`, `jvm`, `python`, `javascript`, `dart`,
  `compatibility`, `benchmarks`, `package-integrity`, and provenance did not
  run.
- Bounded diagnostics artifact `16682770542`
  (`m12-diagnostics-swift-bff0c2ba04e08123039b5bed01f008f205601312`, 24,301
  bytes, SHA-256 `c359935d3876cc3716bec0812e58276baebfa462c1055914d155353f02c77e36`)
  matched the API digest and passed `M12-DIAGNOSTIC-SHA256SUMS` verification;
  metadata, full job log (`460` KB), diagnostics ZIP, and sealed
  `DOWNLOAD-SHA256SUMS` are retained outside Git under
  `target/m12-macos-intel-attempt1/`.
  [Failure diagnostics artifact](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/49124152564/artifacts/16682770542)
- Before dispatch, GitHub showed USD 6.25 used / USD 11.75 remaining of USD
  18.00 included compute (resets in 19 days), 0.1 GB / 2 GB artifact storage,
  USD 0.00 billable usage, and USD 0.00 paid Actions budget with usage blocking
  enabled. Job `151111974563` ran 2,905s (48m 25s; full run 2,914s / 48m 34s).
  At 49 rounded minutes, the run used an estimated USD 3.038 of included
  compute at the standard `macos-15-intel` rate (`USD 0.062/min`), leaving an
  estimated ~USD 8.71 included compute; the timing API reported zero billable
  duration.
  [Run usage](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/49124152564/usage) ·
  [GitHub Actions runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing)

### M12 Intel macOS external validation, attempt 2

**Failed in `dart` AOT compilation (`dart compile exe` missing `codesign` on isolated `PATH`, exit 254) on December 13, 2026.** The manual
`binding-poc-native.yml` run used `implementation/mvp`, `suite=swift`,
`OPENFOOD_APPLE_SWIFT_IOS=0`, and standard `macos-15-intel` (`macOS 15.8.3`
build `24H241`, `Xcode 16.4` `16F6`, Apple Swift `6.1.2`) with a 90-minute job
limit (80-minute validation step). The validation revision was
`9a25428ffa3e8e361aa7f02b7e60c5c220409ba2` and the unchanged production
candidate was `77a7600cec7d1f25d44202164699ccc48d418bbe`. GitHub skipped the
`native` job and ran only `intel-macos`. Native Intel macOS validation remains
open; no automatic retry was performed.
[GitHub Actions run 49138717192](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/49138717192)

- Commit `9a25428` implemented Option B decoupling (`OPENFOOD_APPLE_SWIFT_IOS=0`
  on `macos-15-intel` desktop, `1` on Codemagic M2 ARM64, plus standalone
  `swift-ios` batch), generated a deterministic minimal Xcode project and
  shared scheme in `scripts/test/m12-swift-ios-project.py` +
  `scripts/test/m12-swift-ios.sh` (locally regression-tested; Xcode runtime
  execution remains to be verified on macOS), and reused the host macOS
  release build in `scripts/package/swift.sh` (re-linking only the two
  provider cdylibs with `-headerpad_max_install_names`). Independent read-only
  review returned clean approval after resolving 4 findings (`ONLY_ACTIVE_ARCH=YES
  ARCHS="$host_arch"`, `xcodebuild -list -json` preamble handling, doc table
  totals, and strict `OPENFOOD_APPLE_SWIFT_IOS` validation).
- Fourteen consecutive phases passed in 28m 27s total wall time: setup (1m 19s),
  `cargo` (91s), `rust-msrv` (166s), `notices` (3s), `swift-packaging` (755s /
  12m 35s — down from 22m 18s via host-slice reuse, preserving all 5 Apple
  targets and 3 XCFrameworks), `swift` (128s — 4 SwiftPM consumers + 5/5 ABI),
  `dotnet-packaging` (72s), `dotnet` (35s — exact `.NET 10.0.405`, 7 NuGet
  guards, 4 Rust-free consumers, 5/5 ABI), `jvm-packaging` (32s), `jvm` (56s —
  Kotlin/Java clients, 3 Maven provider configs, 5/5 ABI), `python-packaging`
  (67s), `python` (24s — CPython `3.10.22` `x86_64`, 37/37 tests including
  `test_installed_wheel_shutdown`, 5/5 ABI), `javascript-packaging` (98s),
  `javascript` (5s — Node `v22.0.0`, 9/9 installed tests + 3 provider fixtures),
  and `dart-packaging` (77s — `--web` + `macos_x64`).
- In `dart` (16s, exit 254), all four installed Dart archive configurations
  passed (`core`, `openfood_off`, `openfood_usda`, `providers`), then
  `dart compile exe` in `scripts/test/dart-packages.sh:190` failed with:
  `ProcessException: No such file or directory — Command: codesign -o linker-signed -f -s - .../bundle/openfood_consumer`.
  `scripts/test/dart-packages.sh:39-43` only symlinked `chmod` into the
  isolated Rust-free `$work/tools` `consumer_path` and omitted `/usr/bin/codesign`
  on macOS (`$native_os == osx`). `compatibility`, `benchmarks`,
  `package-integrity`, and provenance did not run.
- Bounded diagnostics artifact `16688390073`
  (`m12-diagnostics-swift-9a25428ffa3e8e361aa7f02b7e60c5c220409ba2`, 35,319
  bytes, SHA-256 `d76dc62bef6cc02b572e51fc45d3f96295eb7eac25f23fe297ea4def1456e8e9`)
  matched the API digest and passed `M12-DIAGNOSTIC-SHA256SUMS`; metadata,
  full job log, diagnostics ZIP, and sealed `DOWNLOAD-SHA256SUMS` are retained
  outside Git under `target/m12-macos-intel-attempt2/`.
  [Failure diagnostics artifact](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/49138717192/artifacts/16688390073)
- Job `151158418583` ran 1,746s (29m 06s; full run 1,753s / 29m 13s). At 30
  rounded minutes, the run used an estimated USD 1.860 of included compute at
  the standard `macos-15-intel` rate (`USD 0.062/min`), leaving an estimated
  ~USD 6.85 of USD 18.00 included compute (resets in 19 days); the timing API
  reported zero billable duration (`USD 0` actual spend).
  [Run usage](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/49138717192/usage) ·
  [GitHub Actions runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing)

### M12 Intel macOS external validation, attempt 3

**Failed in `compatibility` (`compat-swift` `Bus error: 10` / `SIGBUS`, exit 138) on December 13, 2026.** The manual `binding-poc-native.yml` run used
`implementation/mvp`, `suite=swift`, `OPENFOOD_APPLE_SWIFT_IOS=0`, and
standard `macos-15-intel` (`macOS 15.8.3` build `24H241`, `Xcode 16.4` `16F6`,
Apple Swift `6.1.2`) with a 90-minute job limit (80-minute validation step).
The validation revision was `a7b893fccaf0eedf225605f5087dddcb776e3b62` and the
unchanged production candidate was `77a7600cec7d1f25d44202164699ccc48d418bbe`.
GitHub skipped the `native` job and ran only `intel-macos`. Native Intel macOS
validation remains open; no automatic retry was performed.
[GitHub Actions run 49143686385](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/49143686385)

- Commit `a7b893f` symlinked macOS `codesign` into `scripts/test/dart-packages.sh`'s
  isolated Rust-free `$work/tools` `PATH` when `$native_os == osx`, added
  regression test 10 in `scripts/test/m12-apple-test.sh`, and passed
  independent read-only infrastructure review plus all local regressions.
- **All 15 packaging and installed-consumer phases passed (`exit 0`) across
  all seven native Intel SDK ecosystems:** `cargo` (190s), `rust-msrv` (371s),
  `notices` (6s), `swift-packaging` (1,303s — 5 Apple slices & 3 XCFrameworks),
  `swift` (286s — 4 SwiftPM consumers + 5/5 ABI), `dotnet-packaging` (131s),
  `dotnet` (80s — exact `.NET 10.0.405`, 7 guards, 4 consumers, 5/5 ABI),
  `jvm-packaging` (80s), `jvm` (78s — Kotlin/Java clients, 3 Maven configs,
  5/5 ABI), `python-packaging` (108s), `python` (32s — CPython `3.10.22`,
  37/37 tests including `test_installed_wheel_shutdown`, 5/5 ABI),
  `javascript-packaging` (201s), `javascript` (8s — Node `v22.0.0`, 9/9 tests
  + 3 provider fixtures), `dart-packaging` (160s — `--web` + `macos_x64`), and
  `dart` (19s — all 4 archive consumers + standalone AOT `codesign` passed).
- In `compatibility` (189s, exit 138), Rust, Dart, Python (`3.10.22`), and
  JavaScript (`v22.0.0`) compatibility runners all passed, then `compat-swift`
  compiled cleanly and crashed at runtime with `Bus error: 10` (`SIGBUS`).
  `benchmarks`, `package-integrity`, and provenance did not run.
- **Verified root cause (test-harness debug stack overflow; production candidate
  unaffected):** `scripts/test/compatibility.sh` compiles `openfood-uniffi` in
  unoptimized `dev` (`opt-level = 0`) profile (256 functions `>= 4 KiB`; top
  20 frames sum to 512,976 bytes). UniFFI's `async_compat::Compat` polls the
  unoptimized future directly on Swift's macOS `libdispatch` cooperative
  worker thread (512 KiB stack), overflowing the stack guard page (`SIGBUS` on
  macOS x86_64). Locally on Linux x86_64 with Swift 6.4.3, `compatibility.sh
  swift` (`dev` profile) passed at 8 MiB stack and reproduced the exact stack
  overflow crash at `ulimit -s 512` (`SIGSEGV`, exit 139), while the exact same
  `compat-swift` harness linked against `--release` `openfood-uniffi` passed
  cleanly at **both 512 KiB and 256 KiB** stacks (confirming candidate
  `77a7600` release binaries are unaffected).
- Bounded diagnostics artifact `16691227215`
  (`m12-diagnostics-swift-a7b893fccaf0eedf225605f5087dddcb776e3b62`, 39,402
  bytes, SHA-256 `68faa208393916dbd6a6ae871224868d45184088727f59609a3ae736f9c4a465`)
  matched the API digest and passed `M12-DIAGNOSTIC-SHA256SUMS`; metadata,
  full job log, diagnostics ZIP, and sealed `DOWNLOAD-SHA256SUMS` are retained
  outside Git under `target/m12-macos-intel-attempt3/`.
  [Failure diagnostics artifact](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/49143686385/artifacts/16691227215)
- Job `151174261190` ran 3,428s (57m 08s; full run 3,434s / 57m 14s). At 58
  rounded minutes, the run used an estimated USD 3.596 of included compute at
  the standard `macos-15-intel` rate (`USD 0.062/min`), leaving an estimated
  ~USD 3.256 of USD 18.00 included compute (~52.5 Intel macOS minutes until
  reset in 19 days); the timing API reported zero billable duration (`USD 0`
  actual spend).
  [Run usage](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/49143686385/usage) ·
  [GitHub Actions runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing)

### M12 Swift compatibility release-profile remediation

**Infrastructure remediation completed locally on December 13, 2026 (zero hosted
dispatches; Apple runtime verification still required).** Preserved production
candidate `77a7600cec7d1f25d44202164699ccc48d418bbe` without modification.

- **Direct debug stack-overflow mechanism verification:** Running `compat-swift`
  linked against `dev`-profile `target/compatibility/debug/libopenfood_uniffi.so`
  under `gdb` at `ulimit -s 512` reproduced `SIGSEGV` inside `Thread 4
  "DispatchWorker"` (`rbp=0x7ffff631e7f0`, `rsp=0x7ffff629f7e0`, consuming
  ~511.7 KiB into the guard page) at `ring::aead::aes::hw::Key::new` during the
  first TLS 1.3 handshake (`rustls` -> `tokio_rustls` -> `hyper_rustls` ->
  `reqwest` -> `openfood_provider_wire::host::drive` ->
  `openfood_core::routing::get_by_barcode` -> `uniffi` `async_compat::Compat`
  polled inline on Swift's `DispatchWorker` thread).
- **Darwin release-profile remediation and Mach-O checks:** Updated
  `scripts/test/compatibility.sh` to default to `--release` on Darwin (`osx`)
  while preserving test-CA isolation (`target/compatibility/release`,
  `--cfg openfood_internal_test_tls_roots`, explicit collision guard against
  `CARGO_TARGET_DIR`, `unset CARGO_ENCODED_RUSTFLAGS`), validating
  `OPENFOOD_COMPAT_PROFILE` (`debug|release`), setting `-Xlinker -install_name
  -Xlinker @rpath/libOpenFoodBridge.dylib` on `libOpenFoodBridge.dylib` (and in
  `scripts/test/release-benchmarks.sh`), and checking `xcrun otool -D` and
  `xcrun lipo -archs` across all five Darwin Swift compatibility binaries. No
  thread stack sizes were inflated.
- **Constrained worker-thread stack regression & Darwin mocks:** Added
  `scripts/test/swift-compat-stack-test.sh` (using a `compat-swift`-scoped
  `LD_PRELOAD` `pthread_create` interposer that clamps worker stacks via
  `pthread_attr_setstacksize` and logs kernel-enforced `pthread_getattr_np`
  sizes). Locally on Linux x86_64 with Swift 6.4.3, `OPENFOOD_COMPAT_PROFILE=release
  bash scripts/test/compatibility.sh swift` passed all assertions with all 6
  Swift/Rust worker threads bounded to `<= 524,288` bytes (512 KiB) and
  `<= 262,144` bytes (256 KiB). Added Darwin mock test 11 to
  `scripts/test/m12-apple-test.sh` covering default `--release`, test-CA
  isolation, install name, Mach-O arch validation, and error rejections.
- **Local verification & independent review:** `bash -n`, `m12-apple-test.sh`
  (11/11), `swift-compat-stack-test.sh` (512 KiB & 256 KiB),
  `OPENFOOD_COMPAT_PROFILE=release bash scripts/test/compatibility.sh rust`
  (1/1 passed), `m12-{zip,tools,dotnet,phases,native-platform,jvm-classpath,stage}-test.sh`,
  `m12-evidence-test.py` (6/6), `release-portability.sh`, `actionlint`,
  `gitleaks git` + `gitleaks dir scripts`, `git diff --check`, and candidate
  `77a7600` invariance all passed. An independent read-only `research` subagent
  (`Independent Compat Diff Reviewer`) audited the diff and returned `PASS`; its
  non-blocking hardening notes (path normalization, `CARGO_ENCODED_RUSTFLAGS`,
  constructor caching, `RLIMIT_STACK` cap, test env isolation) were applied and
  re-verified.
- **Validation boundary:** Linux reproduction does not certify Apple runtime
  safety on macOS; actual execution on `macos-15-intel` and Codemagic `mac_mini_m2`
  remains mandatory.

### M12 macOS ARM64 external validation (`m12-macos-arm64`, attempt 1)

**Passed on December 13, 2026 UTC (December 14, 2026 local) on Codemagic
Personal `mac_mini_m2` (USD 0 actual spend).** Build `6b1f0a6fdbc5e1154479e793` ran workflow `m12-macos-arm64`
(`M12 native macOS ARM64 installed SDKs`, 100-minute cap) on `implementation/mvp`
at validation revision `39cd05894fb33d4306fe201fd19929f753392142`, descended
from unchanged production candidate `77a7600cec7d1f25d44202164699ccc48d418bbe`.

- **Verified native ARM64 runtimes & host:** `macOS 26.5.1 (25F80)` (`Darwin
  25.5.0`, `arm64`, non-Rosetta), `Xcode 26.6 (17F113)`, `Apple Swift 6.3.3`
  (`arm64-apple-macosx26.0`), `Rust 1.96.0 aarch64-apple-darwin` (plus MSRV
  `1.91.0`), `Node v22.22.2 darwin-arm64`, `CPython 3.10.20 arm64`, `Dart
  3.10.0 macos_arm64` + `wasm-bindgen 0.2.130`, `Zulu OpenJDK 17.0.19` +
  `Kotlin 2.2.21 darwin-aarch64`, and exact `.NET SDK 10.0.405 osx-arm64`.
- **All 19 validation phases passed (`exit 0`, 22m 53s inside `m12-apple.sh`,
  24m 50s total build duration):**
  - Packaging & installed Rust-free consumers across all 7 ecosystems: `cargo`
    (70s, 6 crates + offline consumer), `rust-msrv` (54s, Rust 1.91.0 check),
    `notices` (1s), `swift-packaging` (297s, 5 Apple slices & 3 XCFrameworks),
    `swift` (69s, 4 SwiftPM consumers + 5/5 ABI), `dotnet-packaging` (40s),
    `dotnet` (21s, exact `.NET 10.0.405`, 7 asset guards, 4 consumers, 5/5 ABI),
    `jvm-packaging` (18s), `jvm` (52s, Kotlin/Java clients, 3 Maven configs,
    5/5 ABI), `python-packaging` (40s), `python` (19s, CPython `3.10.20`,
    37/37 tests including `test_installed_wheel_shutdown`, 5/5 ABI),
    `javascript-packaging` (73s), `javascript` (5s, Node `v22.22.2`, 9/9 tests
    + 3 provider fixtures), `dart-packaging` (35s, `--web` + `macos_arm64`),
    and `dart` (9s, all 4 archive consumers + standalone AOT).
  - **ARM64 iOS Simulator SwiftPM Release consumers (`swift-ios`, 299s):**
    Built and executed all four configurations (`core`, `off`, `usda`, `both`)
    via the deterministic Xcode project and shared scheme on `iPhone 17 Pro Max
    / com.apple.CoreSimulator.SimRuntime.iOS-26-5` (`vtool`: `platform
    IOSSIMULATOR`, `minos 16.0`, `sdk 26.5`; `lipo -archs`: `arm64`).
  - **Release-profile cross-language compatibility (`compatibility`, 147s):**
    All 7 SDK compatibility runners passed on real macOS ARM64 (`Rust`, `Dart`,
    `Python`, `JavaScript`, `Swift` with `--release`, `@rpath/libOpenFoodBridge.dylib`
    install name, and `arm64` Mach-O checks, `Kotlin/JVM`, and `C#/.NET 10.0.405`).
  - **Platform benchmarks (`benchmarks`, 120s):** Core (`init_and_register`
    p50 `0.54 us`, `single_provider_uncached` c=1 p50 `36.79 us`,
    `two_providers_cache_hit` c=128 `71,161.25/s`, `sustained_cache_churn`
    `49,600 -> 52,064 KiB` RSS), loopback HTTPS E2E, and all non-Rust FFI/WASM
    p50 baselines (`js_wasm_v8` `68.17 us`, `swift_uniffi` `120.17 us`,
    `node_napi` `199.88 us`, `csharp_c_abi` `202.20 us`, `dart_frb` `301.00 us`,
    `kotlin_jvm_jna` `348.50 us`, `python_pyo3` `377.54 us`).
  - **Package integrity (`package-integrity`, 4s):** Verified all 33 release
    candidate `0.1.0` artifacts, `15` native `arm64` Mach-O libraries, and `9`
    Apple XCFramework slices.
- **Full independent local retrieval & verification (`58/58` files):**
  - Codemagic packaged 46/58 files into `openfood-sdk_1_artifacts.zip`
    (`90,620,887` bytes, SHA-256
    `96da6b72b25b2a90cd3b2df01002f2c81f5b158d40f7555550a2d36f18fb2a85`) and
    exposed the 9 `.jar` and 3 `.whl` files as individual downloads on build
    `6b1f0a6fdbc5e1154479e793`. After retrieving all 12 individual files into
    `target/m12-macos-arm64-attempt1/` (all 13 downloads sealed in
    `DOWNLOAD-SHA256SUMS`), `python3 scripts/test/m12-evidence.py verify
    --stage ... --candidate 77a7600cec7d1f25d44202164699ccc48d418bbe --revision
    39cd05894fb33d4306fe201fd19929f753392142 --channel Codemagic --target
    apple-desktop-arm64` passed (`Verified 58 staged files for Codemagic /
    apple-desktop-arm64`).
  - `sha256sum --strict --check M12-SHA256SUMS` (`58/58` OK),
    `sha256sum --strict --check packages/SHA256SUMS.txt` (`33/33` OK),
    `verify-release-candidate.py 0.1.0 ... --apple-desktop` on a clean copy
    (byte-identical `SHA256SUMS.txt`), `gitleaks dir --redact` on `logs/` (0
    leaks), and independent Linux Mach-O header parsing of all `15/15` native
    desktop `arm64` binaries (`dart`: 3, `python`: 3, `javascript`: 3, `jvm`:
    3, `dotnet`: 3) plus all `9/9` Apple XCFramework slices passed.
- **Allowance & future single-archive hardening:** Build consumed `24m 50s`
  (~25 min of 500 free monthly M2 minutes; ~475 free M2 minutes remaining, paid
  subscription disabled, USD 0 spend). Updated `scripts/test/m12-apple-runner.sh`
  and `codemagic.yaml` so future Codemagic batches self-verify via
  `m12-evidence.py verify` and emit a single `COPYFILE_DISABLE=1`
  `m12-apple-<batch>-<arch>-<revision>.tar.gz` archive plus `.sha256` sidecar,
  preventing fragmented `.jar`/`.whl` downloads.

### M12 Flutter iOS ARM64 simulator external validation (`m12-ios-simulator`, attempt 1)

**Passed on December 14, 2026 UTC on Codemagic Personal `mac_mini_m2` (USD 0
actual spend).** Build `6b1fac0ebddbd5451f9e4d1b` ran workflow
`m12-ios-simulator` (`M12 Flutter iOS ARM64 simulator`, 95-minute cap) on
`implementation/mvp` at validation revision
`c0fc1480a472afef63b00ac4f4061ac822548a43`, descended from unchanged production
candidate `77a7600cec7d1f25d44202164699ccc48d418bbe`.

- **Verified runtimes & host:** `macOS 26.5.1 (25F80)` (`Darwin 25.5.0`,
  `arm64`, non-Rosetta), `Xcode 26.6 (17F113)`, `Apple Swift 6.3.3`, `Rust
  1.96.0 aarch64-apple-darwin`, `Flutter 3.47.9` (`stable`), `Dart 3.13.7`,
  and iOS Simulator `iPhone 17 Pro Max / com.apple.CoreSimulator.SimRuntime.iOS-26-5`.
- **Single sealed archive retrieval & provenance verification (`8/8` files):**
  - Outer Codemagic artifact `openfood-sdk_1_artifacts.zip` (`78,192,099`
    bytes, SHA-256
    `88107ea4872123b9541eb3c625a3885244a7cf48113bc36feb124cdf0b8648b5`, sealed
    in `target/m12-ios-simulator-attempt1/DOWNLOAD-SHA256SUMS`) delivered the
    single sealed archive
    `m12-apple-simulator-arm64-c0fc1480a472afef63b00ac4f4061ac822548a43.tar.gz`
    (`78,246,739` bytes, SHA-256
    `3baaf94ca2f11208efa03d59ff92af824b710e1982b6987fed30c0cdfb2007cd`) and its
    `.sha256` sidecar (`sha256sum --strict --check`: `OK`) with zero
    fragmentation.
  - `python3 scripts/test/m12-evidence.py verify --stage ... --candidate
    77a7600cec7d1f25d44202164699ccc48d418bbe --revision
    c0fc1480a472afef63b00ac4f4061ac822548a43 --channel Codemagic --target
    apple-simulator-arm64` passed (`Verified 8 staged files for Codemagic /
    apple-simulator-arm64`); `sha256sum --strict --check M12-SHA256SUMS`
    passed `8/8 OK`; `cargo_lock_sha256` matched local `Cargo.lock`; `gitleaks
    dir --redact` on `validation.log`, `toolchains.txt`, and
    `flutter-ios-simulator-result.txt` found 0 leaks.
- **Installed Flutter iOS consumer & independent Mach-O verification:**
  - Built release `libopenfood_dart_bridge-aarch64-apple-ios-sim.a`
    (`42,131,944` bytes, 1m 18s; independently verified 943 Mach-O object files,
    `arm64`, `IOSSIMULATOR`), assembled the three Dart archives (1m 20s;
    independently verified exact `THIRD_PARTY_NOTICES.txt` bytes and `arm64`
    `MACOS 13.0.0` dylibs), and built the standalone Flutter iOS simulator app
    (`--simulator --debug`, Rust absent from consumer `PATH`).
  - Independent Mach-O inspection of `openfood-pantry-ios-simulator.app.tar.gz`
    confirmed `Runner.app/Runner` (`LC_BUILD_VERSION`: `IOSSIMULATOR`, `minos
    16.0.0`, `sdk 26.5.0`) and `Runner.app/Runner.debug.dylib` (`arm64` slice
    `14,739,984` bytes linking the `openfood`/`frb_pde_ffi_dispatcher` Rust
    bridge; `x86_64` slice `123,648` bytes without the ARM64 bridge).
  - Executed cleanly on `iPhone 17 Pro Max / iOS-26-5` (4m 55s simulator boot),
    recording `PASS Flutter iOS installed OpenFood consumer` (pantry search,
    pagination, and record-ID lookup).
- **Allowance & remaining limits:** Build duration `15m 31s` (~16 min; ~40–41
  min total used of 500 free monthly M2 minutes, ~459–460 free M2 minutes
  remaining, USD 0 spend). Simulator execution used Flutter Debug mode on iOS
  `26.5` and covered the standalone pantry provider; physical iPhone 15 Pro
  signed Release execution, iOS 16 minimum-runtime floor, and `x86_64` iOS
  simulator SwiftPM execution remain open.

### M12 desktop Safari external validation (`m12-safari`, attempt 1) & infrastructure remediation

**Attempt 1 failed before browser SDK assertions on December 14, 2026 on
Codemagic Personal `mac_mini_m2` (USD 0 actual spend).** Build
`6b1fb2b15b127f6f8cbb1e3a` ran workflow `m12-safari` (`M12 desktop Safari
installed Web SDKs`, 45-minute cap) on `implementation/mvp` at revision
`e014a37f067b31b9bb47af2db77e0bfe2751c78e`, descended from unchanged production
candidate `77a7600cec7d1f25d44202164699ccc48d418bbe`.

- **Failure & allowance:** Build ran `4m 50s` (~5 min used; ~454 free monthly
  M2 minutes remaining, paid subscription disabled, USD 0 spend). Rust release
  WASM/native compilation and `safaridriver --enable` / `/status` readiness
  succeeded, then `tests/integration/dart-packages/browser.py:69` (`POST
  /session` with hardcoded `urllib timeout=20`) timed out (`TimeoutError: timed
  out`) before browser SDK assertions could execute. No failure diagnostic
  archive was captured on Codemagic.
- **Root-cause analysis & infrastructure remediation (genuine Safari preserved;
  no Playwright WebKit substitution):**
  - `tests/integration/dart-packages/browser.py`: Replaced the shared 20s HTTP
    timeout with validated, separated, bounded timeouts
    (`SAFARI_STATUS_TIMEOUT_SECONDS=20`, `SAFARI_SESSION_TIMEOUT_SECONDS=90`
    for cold-start Safari `POST /session`, `SAFARI_REQUEST_TIMEOUT_SECONDS=20`,
    `SAFARI_RESULT_TIMEOUT_SECONDS=45`, hard-capped at `300s`), added
    `--preflight <safaridriver>` verifying genuine Safari session creation,
    loopback navigation + `/verification` callback, and `DELETE /session`
    teardown, and captured `safaridriver` output + structured failure summaries
    (`safari-webdriver-failure.txt`, `safaridriver-output.log`) instead of
    discarding to `DEVNULL`.
  - `scripts/test/m12-safari-preflight.sh` (new) & `scripts/test/m12-apple-runner.sh`
    & `scripts/test/m12-safari.sh`: Runs environment diagnostics (`sw_vers`,
    Safari version, `safaridriver --version`, `launchctl managername`, console
    owner, active `WindowServer`/`Safari`/`safaridriver`/`WebKit` processes),
    stale `safaridriver` cleanup, `sudo -n /usr/bin/safaridriver --enable`,
    best-effort non-fatal first-run preferences, and `browser.py --preflight`
    **before** `rustup`/Dart/npm/`wasm-bindgen` setup and JS/Dart WASM
    compilation so any GUI/Aqua or Remote Automation blocker fails fast (< 2
    min). Preserves all existing JS and Dart Web SDK assertions unchanged.
  - `codemagic.yaml` & `scripts/test/m12-apple-runner.sh`: On `m12-safari`
    failure, packages strictly separated bounded failure diagnostics
    (`target/m12-diagnostics/m12-diagnostics-safari-<arch>-<revision>.tar.gz`
    + `.sha256`, containing `M12-DIAGNOSTICS.json`, `M12-DIAGNOSTIC-SHA256SUMS`,
    and log tails — zero packages or release provenance). Documented Codemagic
    manual **Enable SSH/VNC access** interactive debugging and supervised local
    Mac fallback in `docs/m12-apple-validation.md`.
- **Local verification & validation boundary:** Expanded
  `tests/integration/apple/test_safari_runner.py` (7 deterministic tests
  covering happy path, unexpected marker cleanup, `--preflight`, separated cold
  start timeout, `POST /session` timeout diagnostics + driver termination,
  early driver crash fail-fast, and invalid timeout rejection) and added Test
  13 to `scripts/test/m12-apple-test.sh` (mocked macOS preflight + fail-fast
  before packaging). Local mocks do **not** establish real Safari execution;
  actual macOS Safari validation remains open (no build dispatched).

### M12 desktop Safari external validation (`m12-safari`, attempt 2)

**Passed on December 14, 2026 UTC on Codemagic Personal `mac_mini_m2` (USD 0
actual spend).** Build `6b1fb76b5b127f6f8cbb204e` ran workflow `m12-safari`
(`M12 desktop Safari installed Web SDKs`, 45-minute cap) on `implementation/mvp`
at validation revision `535eb64525efb65b2bca64388cbad083482a1d49`, descended
from unchanged production candidate `77a7600cec7d1f25d44202164699ccc48d418bbe`.

- **Verified genuine Safari & host runtimes:** `macOS 26.5.1 (25F80)` (`Darwin
  25.5.0`, `arm64`, non-Rosetta), `Xcode 26.6 (17F113)`, `Apple Swift 6.3.3`,
  `Rust 1.96.0 aarch64-apple-darwin`, `Node v22.22.2`, `Dart 3.10.0
  macos_arm64`, `wasm-bindgen 0.2.130`, and genuine Apple **`Safari 26.5`**
  (`Included with Safari 26.5 (21624.2.5.11.4)` via `/usr/bin/safaridriver`).
  The pre-build Safari WebDriver preflight (`m12-safari-preflight.sh`) passed
  prior to SDK compilation (`OPENFOOD_SAFARI_PREFLIGHT_DONE=1`).
- **Single sealed archive retrieval & provenance verification (`8/8` files):**
  - Outer Codemagic artifact `openfood-sdk_2_artifacts.zip` (`13,549,376`
    bytes, SHA-256
    `ae3037cc13de00d65d38581e1eac63ea54b4e500f2f87a91fcb8bd63763a6631`, sealed
    in `target/m12-safari-attempt2/DOWNLOAD-SHA256SUMS`) delivered the single
    sealed archive
    `m12-apple-safari-arm64-535eb64525efb65b2bca64388cbad083482a1d49.tar.gz`
    (`13,548,370` bytes, SHA-256
    `0856b50a99863bdb82ed8ecfa0d1e8f84b87824500118a6f6429bfa3901e13ec`) and its
    `.sha256` sidecar (`sha256sum --strict --check`: `OK`).
  - `python3 scripts/test/m12-evidence.py verify --stage ... --candidate
    77a7600cec7d1f25d44202164699ccc48d418bbe --revision
    535eb64525efb65b2bca64388cbad083482a1d49 --channel Codemagic --target
    apple-safari-arm64` passed (`Verified 8 staged files for Codemagic /
    apple-safari-arm64`); `sha256sum --strict --check M12-SHA256SUMS` passed
    `8/8 OK`; `cargo_lock_sha256` matched local `Cargo.lock`; `gitleaks dir
    --redact` on `validation.log` and `toolchains.txt` found 0 leaks.
- **Genuine Safari WebAssembly assertions & independent package verification:**
  - **JavaScript browser SDK (`Safari 26.5`):** Installed the three freshly
    packaged `.tgz` archives offline with Rust absent from consumer `PATH`,
    served and executed `openfood_javascript_bg.wasm` (`2,630,828` B),
    `openfood_off_web_bg.wasm` (`1,299,619` B), and `openfood_usda_web_bg.wasm`
    (`1,290,431` B) in genuine Safari 26.5 -> `POST /verification` 204 ->
    `PASS OpenFood JavaScript browser SDK`.
  - **Dart Web SDK (`Safari 26.5`):** Compiled `main.dart.js` (`1.83s`) from
    the three extracted Pub archives with Rust absent from consumer `PATH`,
    served and executed `openfood_dart_bridge_bg.wasm` (`2,829,403` B),
    `openfood_off_web_bg.wasm` (`1,299,619` B), and `openfood_usda_web_bg.wasm`
    (`1,290,431` B) in genuine Safari 26.5 -> `POST /verification` 204 ->
    `PASS independent OFF and USDA Dart Web archives`.
  - Independent Linux archive inspection verified valid `\x00asm` WebAssembly
    binaries, `arm64` Mach-O native libraries, package metadata, and
    byte-identical `THIRD_PARTY_NOTICES.txt` across all 6 retrieved archives
    (`javascript/*.tgz` and `dart/*.tar.gz`).
- **Allowance & remaining browser limits:** Build duration `3m 16s` (~4 min;
  ~49–50 min total used across all 4 Codemagic builds out of 500 free monthly
  M2 minutes, ~450 free M2 minutes remaining, paid subscription disabled, USD 0
  spend). All three Codemagic M2 batches (`m12-macos-arm64`,
  `m12-ios-simulator`, `m12-safari`) have now passed. Real live staging
  (OFF/USDA proxy CORS/CSP/COOP/COEP across Chromium, Firefox, Safari), iOS
  Safari on physical iPhone, and minimum browser floor confirmation remain open.

## M12 local zero-cost validation, Android API 24 defect discovery, and remaining batch preparation

**Executed locally on December 14, 2026 UTC (USD 0 spend, zero hosted dispatches)** against unchanged production candidate `77a7600cec7d1f25d44202164699ccc48d418bbe`. Covers M12-T01 (NFR-008–034) across all seven authorized local workstreams:

1. **`glibc 2.34` `manylinux_2_34` wheel floor validation (`scripts/test/m12-manylinux-floor.sh`) — PASSED (with execution-mode distinction):**
   - **Linux `x86_64` (native Docker):** Verified candidate `77a7600` stage (`target/m12-arm64-nuget-preflight/preflight-retrieved-test`, 40 files) inside digest-pinned `quay.io/pypa/manylinux_2_34_x86_64@sha256:022042a7dbcc4050204697f37ca473b7196606c57946e32d88b04011afec4e8d` (`glibc 2.34`, `x86_64`, CPython `3.10.22`). Installed exact wheels (`cp310-cp310-manylinux_2_34_x86_64`, `py3-none-manylinux_2_34_x86_64`) with `--no-index` into four isolated venvs (`core` Pantry `Rolled oats (pantry)`, `off`, `usda`, `both`) and ran **`37/37` unit tests with 0 skips** (including `test_installed_wheel_shutdown` and `test_diagnostics`). Evidence retained at `target/m12-glibc234-validation/linux-x86_64.log`.
   - **Linux `aarch64` (`qemu-aarch64` user-mode rootfs):** Verified exact retrieved candidate `77a7600` ARM64 stage (`run 48701195878`, `target/m12-arm64-nuget-preflight/hosted-evidence/stage`, 40 files) against digest-pinned `quay.io/pypa/manylinux_2_34_aarch64@sha256:e23618cb8640de1f505de4f7db58c2b0dd6eb5268340c51190d17d33a46d3254` (`glibc 2.34`, `aarch64`, CPython `3.10.22`). All four isolated consumer environments (`core`, `off`, `usda`, `both`) and **`37/37` unit tests passed with 0 skips** (including `test_installed_wheel_shutdown` and `test_diagnostics`). Retained at `target/m12-glibc234-validation/linux-aarch64.log`. Recorded honestly as `qemu-aarch64` user-mode rootfs execution (not native ARM64 hardware).
2. **Android staging, API 36, Flutter widget tests, and Android API 24 floor — PARTIAL PASS / REAL API 24 CANDIDATE DEFECT FOUND:**
   - **Fresh candidate `77a7600` Android stage (`target/m12-android-77a7600`):** `bash scripts/test/m12-android-stage.sh target/m12-android-77a7600` **PASSED** (NDK `28.2.13676358`, Build-Tools `36.0.0`, Gradle `9.5.0`, Kotlin `2.2.21`, OpenJDK `17`, Flutter `3.50.0-0.3.pre` / Dart `3.15.0`): staged 3 AARs + 3 POMs, 4 Rust-free JVM consumer APKs (`core`, `off`, `usda`, `both`), and `openfood-pantry-android-arm64.apk` (`23.2 MB`), passing `zipalign -c -P 16 4`, `apksigner verify`, third-party notice equality, and 16 KiB LOAD segment alignment across all **53** packaged ELF libraries.
   - **Android 16 (API 36) `x86_64` emulator (`page_size=4096`):** All **4/4** fresh candidate `77a7600` staged JVM APKs (`core`, `off`, `usda`, `both`) **PASSED** (`target/m12-android-77a7600-logs/api36-consumers.log`).
   - **Flutter Pantry widget tests (`examples/flutter/test/pantry_app_test.dart`):** All **3/3 PASSED** with 0 skips against `target/release/libopenfood_dart_bridge.so`.
   - **Android 7.0 (API 24) `x86_64` emulator (minimum API floor) — FAILED (REAL CANDIDATE `77a7600` DEFECT):**
     - `jvm-core.apk`: **PASSED** (`PASS Kotlin, Java and independent Android AARs (primaryCpuAbi=x86_64, core)`).
     - `jvm-off.apk`: Logged `PASS` at `13:00:38.770`, then **1 ms later (`13:00:38.771`) crashed the entire Android process with `SIGSEGV` (`SEGV_MAPERR`, fault addr `0x767891e12df0`)** on thread `OpenFood SDK verification` (`tid 2836`) inside `/system/lib64/libc.so (_Z21pthread_key_clean_allv+143)` called from `pthread_exit+92`.
     - **Root cause verified via tombstone (`target/m12-android-77a7600-logs/api24-tombstone-off.txt`) and `llvm-readelf -d`/`--dyn-syms`:** All three Android `.so` libraries (`libopenfood_uniffi.so`, `libopenfood_off_native.so`, `libopenfood_usda_native.so`) have `FLAGS_1: NOW` (**no `NODELETE`**) while importing `pthread_key_create@LIBC` / `pthread_key_delete@LIBC`. When `client.closeAsync()` drops `NativeProvider` -> `Loaded`, `bindings/provider-native/src/host.rs:110` drops `libloading::Library` -> calls `dlclose()`, which on Android API 24 Bionic immediately unmaps `libopenfood_off_native.so` while the calling thread still holds a registered Rust TLS `pthread_key` destructor pointing into the unmapped `.so`. When the thread exits, `pthread_key_clean_all()` jumps to unmapped memory -> `SIGSEGV`. Candidate `77a7600` was **NOT** modified; maintainer remediation decision is required before Android API 24 can pass.
3. **Local HTTPS browser staging validation (`scripts/test/m12-browser-staging-local.py`) — PASSED:**
   - Verified `tests/integration/browser-staging/settings.test.mjs` (`2/2 pass`), assembled unmodified static site from candidate `77a7600` Safari-verified Dart + npm archives via `m12-browser-staging.sh` (CSP import-map hash `'sha256-ccsAzoAIKyv8XFZ3ZIiCXtN7QSGvjkEJHX3rL6kyB8U='`), served over local ephemeral-TLS HTTPS with `Content-Type: application/wasm`, `COOP: same-origin`, `COEP: require-corp`, `CORP: same-origin`, strict `CSP`, and strict exact-origin OFF/USDA relays (Origin A allowed, Origin B HTTP `403` with absent `Access-Control-Allow-Origin` and `Vary: Origin`).
   - **`Chrome/159.0.8154.58` & `firefox/162.0`:** Both achieved `crossOriginIsolated: true`, `cspViolations: []`, `PASS JavaScript staging lookup and search` + `PASS Dart staging lookup and search` on Origin A, and browser refusal (`FAIL` JS + Dart) on excluded Origin B. Relay audit: `16` allowed `200`, `17` excluded `403`, `0` secret leaks. Report saved to `target/m12-browser-staging-local/report.json`. Public HTTPS live staging (Chromium, Firefox, desktop Safari, physical iOS Safari) remains a separate maintainer-authorized gate.
4. **Minimum-runtime & platform-support policy research:** Empirical binary & spec audit completed across all 7 unresolved policy areas (Swift Linux ARM64, CPython 3.10 Windows ARM64 EOL/missing official installer, Linux uniform `<= GLIBC_2.34` GNU floor, Windows PE `VCRUNTIME140.dll` dependency + OS floor, macOS 13 / iOS 16 / Swift 6.0 `minos` vs runtime certification + Dart/Flutter split, exact `AbortSignal.any` browser floor Chrome 116 / Firefox 124 / Safari 17.4 + single-threaded WASM COOP/COEP optionality, and Linux ARM64 `.NET 10.0.405` parity). Documented in `docs/m12-platform-validation.md` without reducing any declared commitment.
5. **Targeted Linux ARM64 exact `.NET SDK 10.0.405` batch (prepared, NOT dispatched):** Added `scripts/test/m12-linux-arm64-dotnet.sh` and wired `.github/workflows/binding-poc-native.yml` job `linux-arm64-dotnet` to registered main-branch choice `suite=flutter-ios` on `ubuntu-24.04-arm` (`timeout-minutes: 20`, max 21 rounded min = **USD 0.105** included compute, zero automatic triggers).
6. **Option B bounded Intel macOS continuation batch (prepared, NOT dispatched):** Extended `scripts/test/m12-apple-runner.sh` and `scripts/test/m12-apple.sh` with `desktop-continuation` and wired `.github/workflows/binding-poc-native.yml` job `intel-macos-continuation` to registered main-branch choice `suite=rust-ios` on `macos-15-intel` (`timeout-minutes: 45`, step `38m`, upload `4m`, diag `3m`; max 46 rounded min w/ cleanup = **USD 2.852** included compute). Preserves full 7-SDK release-profile `compatibility.sh`, 7-SDK `release-benchmarks.sh`, 30-artifact `--native-desktop` integrity + 15 native `x86_64` Mach-O `lipo -archs` checks, and sealed provenance (`apple-desktop-continuation-x86_64`).
7. **Physical Android ARM64 & iPhone procedures/helpers (prepared):** Added `scripts/test/m12-physical-android.sh` (refuses emulators, requires `arm64-v8a`, verifies stage, runs all 4 JVM APKs, installs staged Pantry APK, records sanitized hardware/page-size/checklist evidence without serials, seals provenance) and `scripts/test/m12-physical-ios-verify.sh` (verifies `codesign --verify --deep --strict`, `lipo -archs arm64`, `vtool -show-build` `platform IOS`, redacts UDIDs/signing identities, seals provenance), documented in `docs/m12-platform-validation.md` and `docs/m12-apple-validation.md`.
- **Local verification & hygiene:** `m12-apple-test.sh` (expanded with checks #15–#18), `test_safari_runner.py` (7/7), `m12-{zip,tools,dotnet,phases,native-platform,jvm-classpath,stage}-test.sh`, `m12-evidence-test.py` (6/6), `bash -n`, `actionlint` (0 errors beyond known `actionlint` 1.7.7 `macos-15-intel` label notice), `git diff --check`, candidate `77a7600` invariance check, and `gitleaks dir --redact` all passed. Independent read-only diff review completed prior to commit.

## M12 Android API 24 native unloading / TLS destructor remediation (`889102a`)

**Completed locally on December 14, 2026 UTC (USD 0 spend, zero hosted dispatches).** Establishes new locally validated production candidate **`889102a62f838f32af3b6c6c3d2f483ca69e2be6`** (superseding `77a7600cec7d1f25d44202164699ccc48d418bbe`) while preserving Android API 24 support without raising the minimum API level. Covers M12-T01 (FR-018–034, NFR-008–026, NFR-029–034).

- **Deterministic reproduction on candidate `77a7600`:**
  - Updated `packages/jvm/tests/android/src/main/java/org/openfood/sdk/fixture/MainActivity.java` and `scripts/test/jvm-android.sh` to run provider load/dispatch/close on dedicated worker threads that are joined (`worker.join(30_000)`) **before** logging `SURVIVED post-close thread termination` and `PASS`, plus a post-`PASS` `logcat` fatal-signal check.
  - Built `target/m12-api24-repro/jvm-off-77a7600.apk` against the unmodified candidate `77a7600` AARs and executed it on Android 7.0 (API 24) `x86_64` (`m12_api24_x86_64`): deterministically reproduced `Fatal signal 11 (SIGSEGV), code 1 (SEGV_MAPERR), fault addr 0x7a7ac354ddf0` in worker thread `OpenFood SDK pr` (`tid 2509`) before `PASS` was ever logged (`target/m12-api24-repro/repro-77a7600.log`, exit code `1`).
- **Root-cause remediation (minimal Android-scoped defense in depth):**
  - `bindings/provider-native/Cargo.toml`: widened existing `libc = "0.2"` dependency cfg to `any(target_os = "linux", target_os = "android", target_vendor = "apple")` (`Cargo.lock` byte-identical; zero new crates).
  - `bindings/provider-native/src/host.rs`: added `open_library()` passing `libc::RTLD_LAZY | libc::RTLD_LOCAL | libc::RTLD_NODELETE` strictly under `#[cfg(target_os = "android")]` (`#[cfg(not(target_os = "android"))]` remains `Library::new(path)`). Protects both official and custom third-party providers across normal close, provider removal, init failure, identity mismatch, concurrent sessions, and cancellation, while preserving `Handle::drop` (`Command::Close`), `NativeSession::drop` (`Command::Cancel`), `OwnedReply::drop` (`openfood_provider_v1_free`), and `Library::drop` (`dlclose` refcount release without leaking loader handles).
  - `scripts/package/jvm.sh`, `scripts/test/dart-android-build.sh`, and `scripts/test/m12-android-stage.sh`: added `-C link-arg=-Wl,-z,nodelete` (`DF_1_NODELETE`) strictly for Android `--target *-linux-android` builds and enforced `DF_1_NODELETE` alongside `>= 16384` ELF `LOAD` alignment on all packaged `libopenfood_*.so` binaries.
- **Repeated load/close memory & thread-survival measurements:**
  - **Linux Rust (`bindings/provider-native/tests/libraries.rs`):** `1,050` sequential `load_provider`+`drop` cycles (exceeding `Plugin` `MAX_PROVIDERS = 1024`, proving zero leaked provider registry handles) + `64` joined OS worker-thread cycles exercising identity mismatch, invalid-config init failure, concurrent OFF+USDA dispatch, and `client.close().await` -> **6/6 PASS** (`0.87s`), `VmRSS before=7688 KiB after=12388 KiB delta=4700 KiB` (one-time initial mapping of `libopenfood_usda_native.so` + runtime warmup; bounded well below 32 MiB ceiling).
  - **Android 7.0 (API 24) `x86_64` (`target/m12-android-remediated-logs/api24-remediated.log`) — 5/5 PASS:**
    - `jvm-core.apk`: `SURVIVED post-close thread termination`, `VmRSS 67968 -> 68552 KiB` (`+584 KiB` across 8 worker-thread cycles) -> **PASS**.
    - `jvm-off.apk`: `SURVIVED post-close thread termination`, `VmRSS 69652 -> 69952 KiB` (`+300 KiB` across 8 cycles incl. invalid-config init failure + concurrent dispatch) -> **PASS**.
    - `jvm-usda.apk`: `SURVIVED post-close thread termination`, `VmRSS 69736 -> 69804 KiB` (`+68 KiB`) -> **PASS**.
    - `jvm-both.apk`: `SURVIVED post-close thread termination`, `VmRSS 70096 -> 70872 KiB` (`+776 KiB`) -> **PASS**.
    - **Un-flagged custom provider proof (`jvm-off-unflagged-custom.apk`, remediated `889102a` `openfood-android` core + unmodified `77a7600` `libopenfood_off_native.so` lacking `DF_1_NODELETE`):** `SURVIVED post-close thread termination`, `VmRSS 69860 -> 69956 KiB` (`+96 KiB`) -> **PASS**, empirically proving `RTLD_NODELETE` in `host.rs` alone protects custom third-party providers on API 24 Bionic.
  - **Android 16 (API 36) `x86_64` (`page_size=4096`, `target/m12-android-remediated-logs/api36-remediated.log`) — 4/4 PASS:** `core` (`167748 -> 168132 KiB`, `+384 KiB`), `off` (`166576 -> 167600 KiB`, `+1024 KiB`), `usda` (`168948 -> 169972 KiB`, `+1024 KiB`), `both` (`159164 -> 160112 KiB`, `+948 KiB`).
- **Comprehensive local validation on candidate `889102a`:**
  - `m12-android-stage.sh target/m12-android-remediated`: **PASS** (`53` packaged ELF libraries verified for 16 KiB LOAD alignment, all `23` `libopenfood_*.so` verified for `DF_1_NODELETE`, `zipalign -c -P 16 4`, `apksigner verify`, notices; `openfood-pantry-android-arm64.apk` `23.1 MB`).
  - `cargo fmt --check`, `cargo clippy --locked -p openfood-provider-native --all-targets -- -D warnings`, `cargo clippy --locked --target aarch64-linux-android -p openfood-provider-native -- -D warnings`, `scripts/test/rust.sh`, `RUSTUP_TOOLCHAIN=1.91.0 cargo check --locked --workspace --all-targets --all-features` (MSRV `1.91.0`), `scripts/test/rust-packages.sh`, `scripts/package/jvm.sh` + `scripts/test/jvm-packages.sh`, `scripts/test/compatibility.sh rust jvm`, `examples/flutter` `flutter test` (`3/3`, 0 skips against rebuilt `libopenfood_dart_bridge.so`), `scripts/test/release-core-benchmark.sh` (`sustained_before_rss_kib=47576`, `sustained_after_rss_kib=47576`, `peak_rss_kib=52380`, `two_providers_cache_hit c=128 p50=38.84 us`), `third-party-notices.py --check`, `cargo audit` (`0` vulnerabilities across 328 deps), `cargo deny check` (`advisories ok, bans ok, licenses ok, sources ok`), `cargo llvm-cov -p openfood-provider-native` (`abi.rs` 86.54%, `plugin.rs` 78.32%, `host.rs` 56.88% lines across 4 unit + 6 library tests), and `gitleaks` (`0` leaks) all **PASSED**.
  - **Independent read-only review (`Independent Candidate Remediation Reviewer`):** **PASS** (zero blocking findings) prior to committing `889102a62f838f32af3b6c6c3d2f483ca69e2be6`.
- **Impact & revalidation matrix:** Documented in [Candidate 889102a impact and revalidation matrix](docs/m12-platform-validation.md#candidate-889102a-impact-and-revalidation-matrix). Prior `77a7600` non-Android evidence is retained strictly under its original SHA where binary/runtime equivalence is demonstrable (`#[cfg(target_os = "android")]` only; `Cargo.lock` unchanged) and is never relabeled as `889102a`.

### M12 Linux ARM64 exact `.NET SDK 10.0.405` external validation (`run 49298769732`), `openfood-provider-native` coverage audit, and Swift Linux ARM64 batch preparation

**Passed on December 14, 2026 UTC on GitHub Actions `ubuntu-24.04-arm` (USD 0.015 included compute, USD 0 actual spend).** Run `49298769732` (`https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/49298769732`) executed workflow `binding-poc-native.yml` with `suite=flutter-ios` on `implementation/mvp` @ `6534a6623049ea6301314da3e73d2c6637afb1db`, descended from unchanged production candidate `889102a62f838f32af3b6c6c3d2f483ca69e2be6`. Only job `linux-arm64-dotnet` executed (`native`, `intel-macos`, and `intel-macos-continuation` were skipped).

- **Verified runtime & timing:** `Linux aarch64` (`7.0.0-1020-azure`), `Rust 1.96.0 aarch64-unknown-linux-gnu`, `dotnet 10.0.405 linux-arm64`, `glibc 2.39`. Job wall time: `2m 45s` (`13:36:03Z`–`13:38:48Z`, 3 rounded min = **USD 0.015** included compute vs USD 0.105 cap; estimated remaining GitHub included compute ~**USD 3.235** of USD 18.00, 0.1/2 GB storage, reset in 18 days, account-level USD 0 paid budget enforced).
- **Phase breakdown:** `dotnet-packaging` (`73s`, exit 0), `dotnet` (`44s`, exit 0 — 4 Rust-free installed NuGet consumers + **6/6** native ARM64 `bindings/provider-native/tests/libraries.rs` tests including the 1,050-cycle/64-thread RSS regression), `compatibility` (`30s`, exit 0 — `Selected .NET SDK 10.0.405`, `0 Warning(s)`, `0 Error(s)`, `PASS C#/.NET compatibility runner`), `package-integrity` (`0s`, exit 0).
- **Retrieved evidence & independent host verification (`target/m12-linux-arm64-dotnet-49298769732/`):**
  - `m12-evidence.py verify --stage ... --candidate 889102a62f838f32af3b6c6c3d2f483ca69e2be6 --revision 6534a6623049ea6301314da3e73d2c6637afb1db --channel "GitHub Actions standard" --target linux-arm64-dotnet-10.0.405`: **PASS (`10/10` files)**.
  - `sha256sum --strict --check M12-SHA256SUMS` (`10/10 OK`), `packages/SHA256SUMS.txt` (`3/3 OK`), `cargo_lock_sha256` matched `Cargo.lock`, `gitleaks dir --redact` found `0` leaks.
  - Independent local Linux host inspection verified all 3 `.nupkg` archives carry valid 64-bit little-endian `EM_AARCH64` ELF `.so` payloads with max symbol version `GLIBC_2.34` (`libopenfood_csharp.so` `9,063,672 B`, `libopenfood_off_native.so` `2,422,840 B`, `libopenfood_usda_native.so` `2,441,296 B`) and byte-identical `THIRD_PARTY_NOTICES.txt`.
- **`openfood-provider-native` coverage audit against `docs/testing-ci-cd-design.md` §8.3 (80% FFI gate) — PASSES (`91.10%` lines):**
  - Clean isolated `CARGO_TARGET_DIR` `cargo llvm-cov` run with instrumented `openfood-off-native` and `openfood-usda-native` libraries (`4` unit + `6` integration library tests, `--ignore-filename-regex '(\.cargo/registry|tests/)'`): `abi.rs` **86.54%** lines (`45/52`, `95.65%` regions), `host.rs` **91.00%** lines (`91/100`, `82.39%` regions), `plugin.rs` **91.96%** lines (`263/286`, `89.91%` regions; includes inline `#[cfg(test)]` module), **TOTAL 91.10% lines (`399/438`) / 88.87% regions** — exceeds the 80% FFI target by +11.1 percentage points (production-only lines also >85% vs the 80% gate) with zero changes to candidate `889102a`. (The earlier `56.88%` `host.rs` reading was caused by stale uncleaned profiles in shared `target/llvm-cov-target`.)
- **Prepared Swift `6.0.3` Linux ARM64 validation batch (NOT dispatched):**
  - Added `scripts/test/m12-linux-arm64-swift.sh` using official Swift `6.0.3` Ubuntu 24.04 `aarch64` (`download.swift.org`, verified HTTP 200) authenticated against Swift.org's pinned 6.x Release Signing Key (`52BB7E3DE28A71BE22EC05FFEF80A866B47A981F`, verified via `gpg --status-fd=1` `VALIDSIG`), exercising `scripts/package/swift.sh`, `scripts/test/swift-packages.sh` (4 Rust-free consumers + 6/6 native ABI library tests), `scripts/test/compatibility.sh swift`, `EM_AARCH64` + `<= GLIBC_2.34` + `SHA256SUMS.txt`, and sealed provenance (`linux-arm64-swift-6.0.3`).
  - Wired into `.github/workflows/binding-poc-native.yml` as job `linux-arm64-swift` on the now-available registered main-branch `suite=flutter-ios` slot (`ubuntu-24.04-arm`, `timeout-minutes: 25`, max 26 rounded min = **USD 0.130** included compute; `scripts/test/m12-linux-arm64-dotnet.sh` retained intact). Updated `scripts/test/m12-diagnostics.py` and `scripts/test/m12-apple-test.sh` Checks #16–#17.

### M12 Swift `6.0.3` Linux ARM64 external validation (`run 49306942106`)

**Passed on December 14, 2026 UTC on GitHub Actions `ubuntu-24.04-arm` (USD 0.045 included compute, USD 0 actual spend).** Run `49306942106` (`https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/49306942106`) executed workflow `binding-poc-native.yml` with `suite=flutter-ios` on `implementation/mvp` @ `289067f11acd9b24726cd852b7edd9013d068d6c`, descended from unchanged production candidate `889102a62f838f32af3b6c6c3d2f483ca69e2be6`. Only job `linux-arm64-swift` executed (`native`, `intel-macos`, and `intel-macos-continuation` were skipped in 0s).

- **Verified runtime, GPG toolchain signature & timing:** `Linux aarch64` (`7.0.0-1020-azure`), `Rust 1.96.0 aarch64-unknown-linux-gnu`, `Swift version 6.0.3 (swift-6.0.3-RELEASE)` (`Target: aarch64-unknown-linux-gnu`, official `download.swift.org` tarball authenticated via `gpg --status-fd=1 --verify` `VALIDSIG` against Swift.org's pinned 6.x Release Signing Key `52BB7E3DE28A71BE22EC05FFEF80A866B47A981F`), `glibc 2.39`. Job wall time: `8m 33s` (`14:17:20Z`–`14:25:53Z`, 9 rounded min = **USD 0.045** included compute vs USD 0.130 cap; estimated remaining GitHub included compute ~**USD 3.190** of USD 18.00, 0.1/2 GB storage, reset in 18 days, account-level USD 0 paid budget enforced). Simultaneously closes **Swift on Linux ARM64** (all 7 SDK ecosystems now validated on Linux ARM64) and the declared **`swift-tools-version: 6.0` minimum floor** on Linux.
- **Phase breakdown (`phase-timings.tsv`):** `swift-packaging` (`277s`, exit 0), `swift` (`92s`, exit 0 — all 4 Rust-free SwiftPM consumers `core`/`off`/`usda`/`both` with `-Xswiftc -warnings-as-errors`: `PASS OpenFood typed Swift client and custom provider`, `PASS SwiftPM installed providers off`, `PASS SwiftPM installed providers usda`, `PASS SwiftPM installed providers off,usda`, plus **6/6** native ARM64 `bindings/provider-native/tests/libraries.rs` tests in `0.48s`), `compatibility` (`74s`, exit 0 — `PASS Swift compatibility runner`), `package-integrity` (`1s`, exit 0).
- **Retrieved evidence & independent host verification (`target/m12-linux-arm64-swift-49306942106/`):**
  - `m12-evidence.py verify --stage ... --candidate 889102a62f838f32af3b6c6c3d2f483ca69e2be6 --revision 289067f11acd9b24726cd852b7edd9013d068d6c --channel "GitHub Actions standard" --target linux-arm64-swift-6.0.3`: **PASS (`10/10` files)**.
  - `sha256sum --strict --check M12-SHA256SUMS` (`10/10 OK`), `packages/SHA256SUMS.txt` (`3/3 OK`), `cargo_lock_sha256` matched `Cargo.lock`, `gitleaks dir --redact` found `0` leaks.
  - Independent local Linux host inspection verified all 3 `.tar.gz` archives (`openfood-swift-0.1.0.tar.gz`, `openfood-off-swift-0.1.0.tar.gz`, `openfood-usda-swift-0.1.0.tar.gz`) carry valid `Package.swift` (`swift-tools-version: 6.0`), `.pc` manifests (`Version: 0.1.0`), `LICENSE-MIT`, `LICENSE-APACHE`, byte-identical `THIRD_PARTY_NOTICES.txt`, and 64-bit little-endian `EM_AARCH64` ELF `.so` payloads with max symbol version `GLIBC_2.34` (`libopenfood_uniffi.so` `9,167,200 B`, `libopenfood_off_native.so` `2,425,424 B`, `libopenfood_usda_native.so` `2,444,280 B`).

### M12 Option B Intel macOS continuation (`run 49314527530`, attempt 1 — FAILED on 38m step timeout during post-verify cleanup; diagnostics only)

**Timed out during temp-directory cleanup on December 14, 2026 UTC on GitHub Actions `macos-15-intel` (USD 2.480 conservative included compute, USD 0 actual spend; NO automatic retry).** Run `49314527530` (`https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/49314527530`) executed workflow `binding-poc-native.yml` with `suite=rust-ios` on `implementation/mvp` @ `1aa6cadd5f75a8fe2ae8c2e2f1723c22ad480380`, descended from unchanged production candidate `889102a62f838f32af3b6c6c3d2f483ca69e2be6`. Only job `intel-macos-continuation` executed (`linux-arm64-swift`, `native`, and `intel-macos` were skipped in 0s).

- **Verified native Intel host & timing:** `macOS 15.8.3 (24H241)` (`x86_64`, non-Rosetta), `Xcode 16.4 (16F6)`, `Apple Swift 6.1.2 (x86_64-apple-macosx15.0)`, `Rust 1.96.0`, `Node v22.0.0`, `Dart 3.10.0 (macos_x64)`, `wasm-bindgen 0.2.130`, `CPython 3.10.22`, `Temurin OpenJDK 17.0.21.1+2`, `.NET SDK 10.0.405`. Job wall time: `39m 09s` (`14:53:40Z`–`15:32:49Z`, 40 rounded min = **USD 2.480** conservative included compute ceiling vs USD 2.852 cap; step span `38m 56s` = 39 min / USD 2.418; conservative estimated remaining GitHub included compute ~**USD 0.710** of USD 18.00, reset in 18 days, account-level USD 0 paid budget enforced).
- **What passed inside the run (confirmed in retrieved bounded diagnostics `target/m12-intel-continuation-49314527530-diag/`, `15/15` `M12-DIAGNOSTIC-SHA256SUMS OK`, `gitleaks` 0 leaks):**
  - **All 10/10 validation phases completed with exit `0`:** `cargo` (`146s`), `notices` (`6s`), `dotnet-packaging` (`226s`), `jvm-packaging` (`470s`), `python-packaging` (`104s`), `javascript-packaging` (`139s`), `dart-packaging` (`100s`), `compatibility` (`488s`), `benchmarks` (`331s`), `package-integrity` (`4s`).
  - **7-SDK `--release` compatibility (including Swift stack-overflow remediation `39cd058`):** `PASS` across all seven SDKs on real native Intel `x86_64` (`Rust` `1/1`, `Dart`, `Python`, `JavaScript`, **`PASS Swift compatibility runner` — zero `Bus error: 10`**, `Kotlin/JVM`, `C#/.NET 10.0.405`).
  - **7-SDK release benchmarks (`benchmark.txt` / `platform-benchmark.txt`):** Complete Rust core + HTTPS E2E (`sustained_before_rss_kib=45848`, `sustained_after_rss_kib=45856`, `peak memory footprint 36,872,192 B` / `35.16 MiB`, `maximum resident set size 49,500,160 B`) + all 7 non-Rust FFI & WASM micro-baselines (`node_napi 615.61 us`, `js_wasm_v8 224.40 us`, `python_pyo3 1300.03 us`, `dart_frb 755.00 us`, `swift_uniffi 475.05 us`, `kotlin_jvm_jna 1251.76 us`, `csharp_c_abi 333.60 us`).
  - **Package integrity (in `package-integrity.txt`) & provenance verification (in GitHub Actions Step 6 log):** `Verified 30 release candidate 0.1.0 artifacts` (`30/30` `shasum -a 256 -c OK`), `Verified 15 native x86_64 Mach-O libraries across 30 host archives`; in the GitHub Actions Step 6 log (`gh run view 49314527530 --log-failed`, run after `m12-apple.sh` exited), `m12-evidence.py record` + `verify` completed at `15:32:29.937Z` & `15:32:30.077Z`: `Verified 46 staged files for GitHub-Actions / apple-desktop-continuation-x86_64`.
- **Exact failure root cause & strict evidence classification:**
  - At `15:32:31.570Z` (**1.5 seconds after `m12-evidence.py verify` finished**, during `trap cleanup_runner EXIT` removing `$tools`), GitHub's 38-minute step timeout fired and skipped Step 7 (`Retain the verified private evidence briefly`). Only the bounded failure diagnostics archive (`m12-diagnostics-intel-continuation-...`, 14 log tails + metadata/checksums, zero packaged archives or `M12-PROVENANCE.json`) was uploaded and retrieved.
  - **Cause of the 3m 07s overrun:** `scripts/test/m12-apple.sh` invoked `cargo build --locked -p openfood-uniffi --features bindgen --bin openfood-bindgen` *without* `remap-rustflags.sh` right after `jvm-packaging` had already built `$CARGO_TARGET_DIR/debug/openfood-bindgen` *with* `remap-rustflags.sh`, causing an unnecessary 187-second (`15:15:38Z`–`15:18:45Z`) full recompile of `openfood-bindgen`.
  - **Remediation applied (NOT dispatched):** Guarded `openfood-bindgen` in `scripts/test/m12-apple.sh` with `if [[ ! -x $OPENFOOD_M12_BINDGEN ]]; then ... fi` (reusing the `jvm-packaging` binary and saving ~3m 07s) and raised the validation step timeout in `.github/workflows/binding-poc-native.yml` from `38` to `40` minutes while keeping the `45`-minute job cap (`USD 2.852` max) unchanged.
  - **Gate status (honest classification):** Diagnostics from `run 49314527530` are **not** counted as a sealed retrieved package archive; Intel macOS sealed package upload remains open pending quota reset (~USD 0.710 conservative remaining vs USD 2.852 cap) or alternative Intel macOS host execution. (Note also: `openfood_off`/`openfood_usda` pure-Python platform wheels carried `macosx_15_0_x86_64` tags while `openfood` carried `macosx_13_0_x86_64`; review wheel platform tag alignment before final multi-platform assembly.)

### M12 local Linux `x86_64` 7-SDK final rebuild on `889102a`, macOS wheel tag investigation, Codemagic/Intel hardening & multi-arch assembly prep

**Completed locally on December 15, 2026 UTC (USD 0 hosted spend; zero hosted workflows dispatched; production candidate `889102a62f838f32af3b6c6c3d2f483ca69e2be6` unchanged).**

- **Final Linux `x86_64` 7-SDK rebuild & sealed provenance (`target/m12-linux-x86_64-889102a/`):**
  - Built and validated on clean revision `58cdd87110ed4f698cdeafa04661b30aace76f9e` (descended from unchanged `889102a`) using exact pinned floor toolchains in `target/openfood-tools/`: `Rust 1.96.0` + MSRV `1.91.0`, `Node v22.0.0` (`SHASUMS256` verified) + `TypeScript 5.9.3`, `Dart 3.10.0` (`linux_x64`, with `--web` WASM), `CPython 3.10.22` (`maturin 1.10.2`, `setuptools 80.9.0`, `wheel 0.45.1`, `auditwheel 6.8.2`, `patchelf 0.19.3`), `wasm-bindgen 0.2.130`, `OpenJDK 17.0.21.1+2` + `Kotlin 2.2.21` + `Maven 3.9.12` + `JNA 5.17.0`, exact **`.NET SDK 10.0.405`** (`linux-x64`, SHA-512 verified), and **`Swift 6.4.3`** (`x86_64-unknown-linux-gnu`, `SWIFT_PACKAGE_BUILD_SYSTEM=native`).
  - **All 19/19 phases exited `0`** (`7m 32s` total): `architecture` (`1s`), `rust-msrv` (`0s`), `notices` (`1s`), `cargo` (`46s`), `dart-packaging` (`2s`), `dart` (`10s`), `python-packaging` (`5s`), `python` (`25s`), `javascript-packaging` (`6s`), `javascript` (`2s`), `jvm-packaging` (`26s`), `jvm` (`45s`), `dotnet-packaging` (`13s`), `dotnet` (`27s`, 6/6 ABI tests), `swift-packaging` (`2s`), `swift` (`34s`, 6/6 ABI tests), `compatibility` (`74s` — all 7 SDKs PASS), `benchmarks` (`127s` — `sustained_before_rss_kib=48552`, `sustained_after_rss_kib=48552`, `peak_rss_kib=52956`; `csharp_c_abi 118.00 us`, `swift_uniffi 159.17 us`, `js_wasm_v8 182.52 us`, `node_napi 219.80 us`, `python_pyo3 358.21 us`, `dart_frb 394.00 us`, `kotlin_jvm_jna 571.13 us`), `package-integrity` (`4s`).
  - **Sealed integrity:** `verify-release-candidate.py 0.1.0` (`33/33` artifacts OK), `sha256sum --strict --check SHA256SUMS.txt` (`33/33 OK`), `scripts/test/release-candidate.py 0.1.0` (`PASS`), `18/18` native `EM_X86_64` ELF `.so`/`.node` payloads verified `<= GLIBC_2.34`, `m12-evidence.py record` + `verify` (`56/56` files, `Local Linux x86_64` / `linux-x86_64-all-7-sdks`), `gitleaks` `0` leaks.
- **macOS Python provider wheel deployment-tag investigation (`macosx_15_0` vs `macosx_13_0`):**
  - Root cause confirmed: `m12-apple.sh` exports `MACOSX_DEPLOYMENT_TARGET=13.0`; `maturin 1.10.2` honors that target (`macosx_13_0_<arch>`), whereas `setuptools 80.9.0` (`bdist_wheel` -> `sysconfig.get_platform()` -> `_osx_support.get_platform_osx`) reads CPython's compile-time `_config_vars['MACOSX_DEPLOYMENT_TARGET']` (`11.0` on Codemagic `uv` Python -> `macosx_13_0_arm64`, vs `15.0` on GitHub `actions/setup-python` CPython `3.10.22` -> `macosx_15_0_x86_64`).
  - Binary inspection of retrieved Codemagic ARM64 wheels confirmed `LC_BUILD_VERSION(platform=1, minos=13.0.0, sdk=26.5.0)` across all three wheels, with `openfood_off`/`openfood_usda` linking only `/usr/lib/libiconv.2.dylib` and `/usr/lib/libSystem.B.dylib` (zero `libpython`). No wheels were retagged (Intel binaries not yet retrieved and macOS 13 runtime not yet tested; candidate `889102a` preserved). Added read-only Mach-O `LC_BUILD_VERSION` + `LC_LOAD_DYLIB` reporting for Python wheels in `scripts/test/m12-apple.sh`.
- **Codemagic `889102a` Apple rebuild preparation (NOT dispatched):**
  - All three workflows (`m12-macos-arm64`, `m12-ios-simulator`, `m12-safari`) in `codemagic.yaml` & `scripts/test/m12-apple-runner.sh` are pinned to `889102a`, seal single `m12-apple-<batch>-*.tar.gz` + `.sha256` archives, now also seal bounded `m12-diagnostics-<batch>-*.tar.gz` + `.sha256` failure diagnostics across all three workflows, and skip unnecessary `$tools` deletion on ephemeral CI success. Expected combined M2 usage ~45 min (240m cap) vs ~450/500 free M2 min remaining (USD 0).
- **Post-reset Intel macOS workflow hardening (NOT dispatched):**
  - Added `scripts/test/m12-apple-finalize.sh` and `--stage-only` support in `scripts/test/m12-apple-runner.sh` (skipping ephemeral `$tools` deletion on success).
  - Updated `.github/workflows/binding-poc-native.yml`: `intel-macos-continuation` (`suite=rust-ios`) raised to post-reset `60m` job cap (`USD 3.782` max included compute, expected ~35–37m / ~USD 2.23–2.29) with `48m` `--stage-only` validation, independent `4m` `seal` step (`if: !cancelled() && (success() || hashFiles('.../.m12-validation-complete') != '')`) strictly checking every phase exited `0`, independent `5m` artifact upload gated on `steps.seal.outcome == 'success'`, and failure diagnostics gated on `steps.seal.outcome != 'success'`. Same decoupled seal/upload protection applied to `intel-macos` (`suite=swift`).
- **Multi-architecture assembly tooling, inventory & policy audit:**
  - Added `scripts/package/m12-assemble-inventory.py` and `scripts/test/m12-assemble-inventory-test.py` (verifies `M12-PROVENANCE.json` + `M12-SHA256SUMS`, rejects unsealed/legacy dirs and superseded `77a7600` Android stages, refuses incomplete staging, and builds `OPENFOOD_{DART,JS,JVM,DOTNET}_NATIVES_DIR` + `ASSEMBLY-PROVENANCE.json`).
  - Live inventory against `target/` confirmed **11/39** multi-arch slices currently sealed on disk on `889102a` (`9` in `m12-linux-x86_64-889102a`, `1` in `m12-linux-arm64-dotnet-49298769732`, `1` in `m12-linux-arm64-swift-49306942106`) and **28/39** remaining on disk (note: external `/home` disk cleanup between `06:08` and `06:22` local time freed ~164 GB and removed prior local `target/` copies including `m12-android-remediated` and `77a7600` extractions; `m12-android-remediated` is locally regenerable at USD 0 via `scripts/test/m12-android-stage.sh`).
  - Audited Policy Items #1–#7 in `docs/m12-platform-validation.md` against `docs/mvp-scope.md`, `docs/non-functional-requirements.md`, and all 7 ecosystem manifests: zero silent narrowing; fixed stale `77a7600` / Android API 24 / Safari prose, tightened Policy #4A/#5A tested-vs-targeted OS wording, and flagged the Python multi-CPython wheel ABI distribution question (`cp310`/`cp311` vs `requires-python = ">=3.10"`).

### M12 durable evidence archive & Android `889102a` artifact regeneration

**Completed locally on December 15, 2026 UTC (USD 0 hosted spend; zero hosted workflows dispatched; production candidate `889102a62f838f32af3b6c6c3d2f483ca69e2be6` unchanged).**

- **Regenerated & verified Android `889102a` stage (`target/m12-android-889102a/`, preserved in `m12-evidence-archive/sealed/m12-android-889102a/`):**
  - Built on clean revision `358b29ac11c96e283b6c1e52da22fb681149b2c2` (descended from unchanged `889102a`) using `scripts/test/m12-android-stage.sh` (`Rust 1.96.0`, `Android NDK 28.2.13676358`, `Build-Tools 36.0.0`, `Gradle 9.5.0`, `JVM 17`, `Kotlin 2.2.21`, `Flutter 3.50.0-0.3.pre`; `2m 33s`).
  - Verified all 3 Android AARs (`arm64-v8a` + `x86_64`, POM, sources, javadoc, exact `THIRD_PARTY_NOTICES.txt`), all 4 JVM consumer APKs (`jvm-core`, `jvm-off`, `jvm-usda`, `jvm-both`), and the Flutter ARM64 Release APK (`openfood-pantry-android-arm64.apk`): **5/5 APK signatures (`apksigner verify`) & 16 KiB ZIP alignment (`zipalign -c -P 16 4`)**, **53/53 ELF 16 KiB `PT_LOAD` alignment**, **23/23 `libopenfood_*.so` `DF_1_NODELETE` flags**, **`m12-evidence.py verify` (`17/17` files)**, and **`gitleaks` `0` leaks**.
  - Key SHA-256 digests (`m12-evidence-archive/sealed/m12-android-889102a/M12-SHA256SUMS`): `openfood-android-0.1.0.aar` `42855e20...1dd6cee`, `openfood-off-android-0.1.0.aar` `66ad49f8...ab526cd`, `openfood-usda-android-0.1.0.aar` `5ce150ea...4e5360`, `openfood-pantry-android-arm64.apk` `43b772e8...16844b`. (Emulator runtime tests were not re-run on these regenerated hashes; all original Android API 24 `5/5` and API 36 `4/4` emulator validation records for unchanged candidate `889102a` remain preserved intact above; physical Android ARM64 hardware execution remains open.)
- **Durable git-ignored evidence archive (`m12-evidence-archive/`, outside `target/`):**
  - Added `/m12-evidence-archive/` to `.gitignore`, created `scripts/package/m12-preserve-evidence.py` (strictly verifies `M12-PROVENANCE.json` / `M12-SHA256SUMS` / `checksum_manifest_sha256` or `M12-DIAGNOSTIC-SHA256SUMS`, refuses overwrites and unsealed files, applies `chmod -R a-w` read-only protection, and maintains `ARCHIVE-MANIFEST.json`, `ARCHIVE-SHA256SUMS`, `README.txt`, and `DO_NOT_DELETE_RELEASE_EVIDENCE`), and updated `scripts/package/m12-assemble-inventory.py` default `--roots` to `[m12-evidence-archive/sealed, target]`.
  - Preserved and verified all 4 sealed `889102a` stages (`m12-linux-x86_64-889102a` 56 files, `m12-linux-arm64-dotnet-49298769732` 10 files, `m12-linux-arm64-swift-49306942106` 10 files, `m12-android-889102a` 17 files) + segregated Intel `run 49314527530` diagnostics (`m12-evidence-archive/diagnostics/m12-intel-continuation-49314527530-diag`, 15 files) = **120 checksummed archive files** (117 read-only staged/diagnostic files + 3 top-level index/marker files; `163 MB`, `gitleaks` `0` leaks).
  - Durable-only inventory (`m12-assemble-inventory.py inventory --roots m12-evidence-archive/sealed`, completely independent of `target/`) reports **13/39 direct `889102a` slices** (`26/39` remaining). Expanded `scripts/test/m12-assemble-inventory-test.py` (`4/4` tests PASS, including `target/` deletion resilience and read-only durability verification).

### M12.1 Public Beta Readiness (`0.1.0-beta.1` staged release restructuring & pre-publication audit)

**Prepared locally on December 15, 2026 UTC under the maintainer-approved staged public release strategy (`M12.1 → M13.1 0.1.0-beta.1 → M12.2 → M13.2 0.1.0`; USD 0 hosted spend; zero hosted workflows dispatched; production candidate `889102a62f838f32af3b6c6c3d2f483ca69e2be6` unchanged; repository remains private pending explicit maintainer approval).**

- **Milestone & specification restructuring (zero weakened or removed criteria):**
  - Updated `docs/implementation-roadmap.md`, `docs/requirements-traceability-matrix.md`, `docs/testing-ci-cd-design.md`, `docs/security-license-compliance.md`, `docs/release-validation.md`, and `docs/m12-platform-validation.md` to split M12/M13 into **M12.1 (Public Beta Readiness)**, **M13.1 (Public Beta Release `0.1.0-beta.1`)**, **M12.2 (Full Release Readiness)**, and **M13.2 (Full `0.1.0` Release)**.
  - Preserved every original M12 full-release gate verbatim under M12.2 and added the **Post-Public M12.2 Free Standard GitHub-Hosted Runner Plan** (`ubuntu-24.04-arm`, `windows-2025`, `windows-11-arm`, `macos-15`, `macos-15-intel` + Codemagic M2 fallback) to close the remaining 26/39 slices at USD 0 once public visibility is enabled.
- **Comprehensive pre-publication security, privacy, licensing & dependency audit:**
  - **Secrets & credentials:** `gitleaks git --redact --log-opts="--all"` across all 226 commits (`10.64 MB`) = **0 leaks**; full-history regex scan for private keys, cloud/API/registry tokens, keystores, and `.env` = **0 matches**; `.env` (mode `0600`) has never been tracked; zero physical UDIDs, Apple Team IDs, Android serials, or private LAN IPs.
  - **Dependency & license security (`2026-12-15`):** `cargo audit --deny warnings` PASS (`1,650` advisories, `328` crates, `0` vulnerabilities); `cargo deny --locked check` PASS (`advisories ok, bans ok, licenses ok, sources ok`); `third-party-notices.py --check` PASS (root + 3 Python mirrors); `MIT OR Apache-2.0` + ODbL/CC0 compliance verified.
  - **Hygiene cleanups applied now:** Removed accidentally tracked internal AI harness doc `skills/system/run-workflow/SKILL.md` (`git rm`) and redacted the private Codemagic app URL in `docs/binding-packaging-poc.md:88`.
  - **Pre-visibility-flip maintainer gates (surfaced for explicit approval before M13.1):** (1) Merge `implementation/mvp` → `main` (`main` currently holds 189 local workstation home-directory path lines in `experiments/architecture-comparison/results/` and legacy `binding-poc-native.yml` lacking `persist-credentials: false`); (2) delete 8 stale remote PoC branches on `origin` (`binding-poc-*`, `codex/poc007-acceptance-gates`, plus local `codex/poc007-acceptance-gates`); (3) decide on Git commit history metadata (`188` commits with the maintainer's personal commit-author email, `2` historical PoC commits `51535fb`/`aefbde7` containing local workstation home-directory paths: accept vs `git filter-repo` while private); (4) audit/purge old private Actions run logs before visibility flip; (5) enable GitHub Private Vulnerability Reporting.
- **Public documentation, Beta Release Manifest & 7-ecosystem versioning:**
  - Refreshed `README.md` (beta status, 7-ecosystem installation table, transparent support & validation matrix), `SECURITY.md`, `CONTRIBUTING.md`, `CHANGELOG.md`, and `scripts/release/changelog.sh` to remove private-development phrasing while honestly documenting M12.2 deferred gates.
  - Created `docs/m12-beta-release-manifest.md` listing ONLY the 13/39 verified durable `889102a` artifact slices (`m12-evidence-archive/sealed/`) with exact SHA-256 checksums, explicitly excluding diagnostics (`run 49314527530`) and prior `77a7600` records from downloadable beta binaries, and defining consistent 7-ecosystem beta versioning (`0.1.0-beta.1` SemVer / `0.1.0b1` PEP 440 + prerelease dependency ranges) without relabeling existing `0.1.0` candidate `889102a` archives.
  - Updated `scripts/package/verify-release-candidate.py` to normalize SemVer prereleases (`0.1.0-beta.1` → PEP 440 `0.1.0b1`) when verifying Python wheels and reject mislabeled `0.1.0` wheels under `0.1.0-beta.1`.
- **GitHub Actions public-repository hardening:**
  - Hardened all 4 workflows (`.github/workflows/production-rust.yml`, `production-sdks.yml`, `release-candidate.yml`, `binding-poc-native.yml`): `workflow_dispatch`-only while private, `permissions: contents: read`, explicit `concurrency` groups, 40-char SHA-pinned actions, `persist-credentials: false`, pinned `cargo-audit 0.23.0` / `cargo-deny 0.22.3` / `nightly-2026-12-01` / `wheel==0.45.1` / `auditwheel==6.8.2` / `patchelf==0.19.3.0`, `npm install --ignore-scripts`, SHA-256 verification on Kotlin `2.2.21` + all 4 Maven Central JAR downloads in `release-candidate.yml`, and removed `"private"` upload step labels from `binding-poc-native.yml`.

### M13.1 Pre-Publication Transition Preparation & Isolated History-Rewrite Dry Run

**Prepared locally on December 15, 2026 UTC (`docs/m13-1-transition-plan.md`; USD 0 hosted spend; zero hosted workflows dispatched; zero destructive remote operations executed; repository remains private; `m12-evidence-archive/` untouched).**

- **Verified private pre-rewrite backup (`m13-transition-backup/backup/`, git-ignored via `/m13-transition-backup/`, mode `0700` / files `0400`):**
  - Created and SHA-256 verified (`BACKUP-SHA256SUMS` `6/6 OK`) `openfood-sdk-pre-rewrite.bundle` (`git bundle verify` PASS, `--all`, 3,877 objects), `local-refs-snapshot.txt`, `remote-refs-snapshot.txt`, `actions-runs-inventory.json` (all 40 historical runs), `actions-artifacts-inventory.json` (all 3 unexpired artifacts), and `repo-metadata-snapshot.json`, plus `m13-transition-backup/issues-audit-snapshot.json` (all 20 issues & 5 comments).
- **Isolated `git-filter-repo 2.47.0` dry run (`m13-transition-backup/dry-run-clone/`, 0 remotes):**
  - Simulated fast-forward merge of `implementation/mvp` (`5abf600`) into `main` (`cf3e356`), deletion of all 8 stale PoC branches (all verified 0 commits ahead), personal-email mailmap -> GitHub noreply (`124069095+mehmetbahadirgungor@users.noreply.github.com`), historical workstation-path & Codemagic-URL blob sanitization (`--replace-text`), internal AI harness removal (`--invert-paths --path skills/`), and `--replace-refs delete-no-add`.
  - Dry-run verification: `230` -> `229` commits (`96189cb` pruned as empty; 29 earliest commits unchanged), ONLY `main` and `implementation/mvp` reachable (`8897a2d91e4deaa93c0d6d0c3aa633f399026239`), **0** personal emails, **0** workstation paths/`/home/`/`/Users/`, **0** private Codemagic app IDs, **0** `skills/` commits, `gitleaks git --redact --log-opts="--all"` **0 leaks** (`226` commits, `10.66 MB`), `git fsck --full --strict` **PASS** (`229/229`).
- **Exact commit mapping & cryptographic source equivalence proof:**
  - Full 230-entry commit map archived read-only (`m13-transition-backup/dry-run-commit-map.txt`, SHA-256 `061bee27e637cd38b9964842b2697c5c4b894802aff197d94c238e44e9f0cc9b`).
  - Production candidate `889102a62f838f32af3b6c6c3d2f483ca69e2be6` deterministically maps to `5458febf9c23e1cdc131ea50bf8ea491446a0340` with **9/9 exact Git object hash matches** across `Cargo.toml`, `Cargo.lock`, `rust-toolchain.toml`, `LICENSE-MIT`, `LICENSE-APACHE`, `THIRD_PARTY_NOTICES.txt`, `crates/`, `bindings/`, and `packages/` (only 2 non-production files differ: redacted `docs/binding-packaging-poc.md` and removed `skills/system/run-workflow/SKILL.md`).
  - `5abf600` -> `8897a2d91e4deaa93c0d6d0c3aa633f399026239` matches **100% byte-for-byte** across the entire root tree (`3c191708647328df02fad71c0de3ccf098ac1e88`, all 767 files).
- **Immutable provenance preservation & post-rewrite crosswalk plan:**
  - `m12-evidence-archive/` remains completely untouched (`m12-preserve-evidence.py verify`: `4` sealed stages = 13/39 slices, `1` diagnostic bundle, `120` checksummed files). Post-rewrite `main` will add one clean provenance-crosswalk commit updating `M12_CANDIDATE` (`5458feb...`), `binding-poc-native.yml` ref guards (`refs/heads/main`), `m12-assemble-inventory.py` alias support (`889102a -> 5458feb`), and doc cross-references without touching historical evidence files.
- **Exhaustive CI, metadata, issues & docs audit:**
  - **Critical finding:** `40/40` historical GitHub Actions run metadata records expose the maintainer's personal commit-author email and must be deleted while private (all 3 unexpired artifacts are already preserved in `m12-evidence-archive/`, and all 40 runs are backed up in `actions-runs-inventory.json`).
  - **GitHub Private Vulnerability Reporting timing:** Returns HTTP `404` on private repositories; must be enabled immediately after switching visibility to `public` (Step 9 of `docs/m13-1-transition-plan.md`).
  - **20 GitHub Issues & 5 comments:** `0` sensitive matches (`0` personal emails, paths, URLs, credentials); optional hygiene to close completed milestone issues `#6`–`#19`. **0** secrets/variables/environments/deploy keys/webhooks/PRs; `default_workflow_permissions: read`; **0** broken relative markdown links across 10 core public docs.

## Next eligible work

**M13.1 Pre-Publication Transition — STOPPED AT SAFEGUARD #5 BEFORE PUBLIC EXPOSURE (`private: true`, 0 tags, 0 releases, 0 registry uploads):**
- **Completed on private `origin/main` (December 15, 2026 UTC; USD 0 hosted spend; `m12-evidence-archive/` untouched):**
  - **Safeguard #1 (Backup):** Refreshed read-only backup `m13-transition-backup/backup-final-291d5fa/` (`51/51` `BACKUP-SHA256SUMS` OK, `openfood-sdk-pre-rewrite-final.bundle` verified, **`40/40`** historical CI log ZIPs archived, metadata/issues/comments/Actions snapshots + `m12-evidence-archive` checksum mirrors).
  - **Safeguards #2 & #3 (Unified-name rewrite & equivalence):** Re-ran `git-filter-repo 2.47.0` unifying all `230/230` commit authors as `Mehmet Bahadır Güngör <124069095+mehmetbahadirgungor@users.noreply.github.com>`. Recomputed candidate SHA: `889102a62f838f32af3b6c6c3d2f483ca69e2be6` -> **`b75a98ca416cdd6f2a08734ccca20b966de5b7c2`** (`9/9` exact Git object hash matches across all production paths; `291d5fa` -> `f489ae30f0ccd3b464dd0380ff69f7f8ed618d60` identical root tree `8e11369391d1092d16bdb78ed02873bfb85c5859`; `0` leaks; `git fsck --full --strict` PASS; independent read-only review PASS).
  - **Safeguard #4 (Recursive release-bundle audit):** Verified `0` leaks across all distributable `packages/` (`42` files / `836` nested members / `36` binaries), Android `aar/` (`12` files / `500` members / `6` binaries), and `4/4` `M12-PROVENANCE.json`. Identified local workstation/AI-harness paths in `m12-linux-x86_64-889102a/logs/*.txt` (`12/20`) and `platform-benchmark.txt`, plus Android Debug signing (`CN=Android Debug`) on `consumers/*.apk`; public prerelease assets will strictly exclude raw `logs/`, `platform-benchmark.txt`, and `consumers/*.apk`.
  - **Safeguards #6 & #7 (CAS rewrite, provenance crosswalk & private cleanup):** Switched local Git author to `Mehmet Bahadır Güngör <124069095+mehmetbahadirgungor@users.noreply.github.com>`; pushed `main` (`f489ae30...`) and deleted all 8 PoC branches + `implementation/mvp` using explicit `--force-with-lease` expected SHAs; consolidated `origin` to `main` only; purged **40/40** private GitHub Actions runs (`0` runs, `0` artifacts remaining); disabled Wiki & Projects; closed completed issues `#6`–`#19` and updated `#20`; committed post-rewrite provenance crosswalk (`b75a98ca...`, `refs/heads/main` workflow guards, `889102a -> b75a98ca` alias in `m12-assemble-inventory.py` without touching `m12-evidence-archive/`).
- **HARD STOP AT SAFEGUARD #5 — RESOLVED VIA AUTHORIZED OPTION B (December 15, 2026 UTC; M13.1 `v0.1.0-beta.1` PUBLISHED & VERIFIED; USD 0 spend):**
  - Renamed original repository to permanently private `mehmetbahadirgungor/openfood-sdk-private-archive` (`id=1470135409`, `private: true`, anonymous API/web `HTTP 404`).
  - Created fresh independent repository `mehmetbahadirgungor/openfood-sdk` (`id=1497366709`, `fork: false`, `parent: null`, `network_count: 0`, `default_branch: main`, `has_wiki: false`, `has_projects: false`, `delete_branch_on_merge: true`, `default_workflow_permissions: read`), pushed sanitized `main`, and verified **`9/9` historical unsanitized SHAs return `HTTP 404` (web) / `404`–`422` (API)**.
  - Remediated independent pre-public audit finding (POSIX tar header username in 6 locally built Dart/Swift `.tar.gz` archives) via portable `scripts/package/create-tar-gz.py` (`aafec67`, zero change to candidate `b75a98ca`), sealed normalized `m12-linux-x86_64-b75a98c` into `m12-evidence-archive/` (`5` sealed stages, `1` diagnostic bundle, `156` checksummed files, untouched original `889102a` stages preserved), and passed independent re-audit (**PASS, 0 blockers** across `1,566` headers + `1,398` nested members).
  - Flipped `mehmetbahadirgungor/openfood-sdk` to **`public`**, enabled **Private Vulnerability Reporting** (`enabled: true`) and **`main` branch protection** (`allow_force_pushes: false`, `allow_deletions: false`, `pr_reviews: 1`), opened M12.2 tracking issue **`#1`**, tagged `v0.1.0-beta.1` (`aafec67`), and published **GitHub Prerelease `v0.1.0-beta.1`** with **9 audited assets** (`BETA-RELEASE-SHA256SUMS.txt` + 4 `.tar.gz` bundles + 4 `.sha256` sidecars; zero logs, zero diagnostics, zero debug APKs, zero registry publication).
  - Post-publication anonymous verification PASS: anonymous `git clone` (`232` commits, `gitleaks` `0` leaks), anonymous download + `sha256sum --strict --check` (`4/4 OK` + `4/4` sidecars), `Actions runs: 0`, archive repo strictly `404`.

### M12.2 Public Standard-Runner Platform Matrix (`39/39` Slices Sealed on `b75a98ca`)

**Completed on December 15, 2026 UTC on free public standard GitHub-hosted runners (`mehmetbahadirgungor/openfood-sdk`, `id=1497366709`, USD 0 actual spend; `openfood-sdk-private-archive` runs = `0`; production candidate `b75a98ca416cdd6f2a08734ccca20b966de5b7c2` invariant with 0 bytes diff).**

- **Workflow & test infrastructure fixes (zero production source changes):**
  - `d723fbe`: Enabled concurrent per-suite `workflow_dispatch` runs (`macos-arm64`, `ios-simulator-arm64`, `safari-macos`, `intel-swift-ios`, plus existing Linux/Windows/Intel jobs) and native Apple Silicon GitHub Actions support in `scripts/test/m12-apple-runner.sh`.
  - `661f347` & `d3397e3`: Raised tight 5–10s local fixture startup poll loops to 60s with explicit timeout diagnostics in `scripts/test/dart-packages.sh`, `scripts/test/compatibility.sh`, and `scripts/test/release-benchmarks.sh` after loaded `macos-15` runs hit silent startup-wait timeouts (`49482959036`, `49496533035`).
  - `eaf5bb0`: Fixed a real macOS Python packaging defect uncovered by `m12-assemble-inventory.py` (`setuptools` emitted bogus `macosx_13_0_universal2` tags on single-arch `arm64` wheels and `macosx_15_0_x86_64` on Intel wheels despite single-arch `minos=13.0.0` payloads). Enforced explicit `--plat-name=macosx_13_0_<arch>` and rejected `universal2` mismatches in `scripts/package/python.sh`, added `scripts/test/m12-macos-python.sh`, and tightened `m12-assemble-inventory.py` to require `macosx_13_0_x86_64` / `macosx_13_0_arm64`.
- **10 new verified & durably preserved public-runner M12.2 stages (`m12-evidence-archive/sealed/`, all `candidate=b75a98ca`, `gitleaks` 0 leaks):**
  - `m12-linux-arm64-49482926090` (`ubuntu-24.04-arm`, `48/48` files, `30/30` packages, `16/16` phases, `CPython 3.10.22`, `dotnet 10.0.405`)
  - `m12-windows-x64-49482933049` (`windows-2025`, `48/48` files, `30/30` packages, `CPython 3.10.11`, `dotnet 10.0.405`)
  - `m12-windows-arm64-49482939565` (`windows-11-arm`, `48/48` files, `30/30` packages, `CPython 3.11.9`, `dotnet 10.0.405`)
  - `m12-macos-intel-49482946134` (`macos-15-intel`, `57/57` files, `33/33` packages incl. 5-slice XCFrameworks, `18/18` phases)
  - `m12-intel-swift-ios-49482952447` (`macos-15-intel`, `8/8` files — closes native **`x86_64` SwiftPM iOS Simulator** `minos 16.0`, all 4 configs PASS)
  - `m12-macos-arm64-49505385199` (`macos-15`, `58/58` files, `33/33` packages incl. 5-slice XCFrameworks & ARM64 SwiftPM iOS Simulator, `18/18` phases)
  - `m12-ios-simulator-arm64-49482966072` (`macos-15`, `8/8` files — Flutter `3.47.9` ARM64 iOS Simulator `minos 16.0` PASS)
  - `m12-safari-macos-49482972846` (`macos-15`, `8/8` files — genuine `Safari 27.2` JS/TS + Dart Web WASM PASS)
  - `m12-macos-python-arm64-49581489443` (`macos-15`, `8/8` files — all 3 wheels verified `macosx_13_0_arm64`, single-arch `arm64`, `minos 13.0`)
  - `m12-macos-python-x64-49581500480` (`macos-15-intel`, `8/8` files — all 3 wheels verified `macosx_13_0_x86_64`, single-arch `x86_64`, `minos 13.0`)
- **Complete `39/39` inventory, multi-architecture staging & independent read-only audit (`PASS`):**
  - `m12-preserve-evidence.py verify`: **15 sealed stages**, `1` diagnostic bundle, **475 checksummed files** (all read-only; original immutable `889102a` stages untouched).
  - `m12-assemble-inventory.py inventory --roots m12-evidence-archive/sealed`: **`39` `SEALED_CANDIDATE`**, **`0` `EQUIVALENT_PRIOR`**, **`0` `MISSING`** (`29` direct `b75a98ca` + `10` immutable `889102a` pre-rewrite source-equivalent alias slices).
  - `m12-assemble-inventory.py stage-natives --roots m12-evidence-archive/sealed --output target/m12-multiarch-stage-check`: **PASS — 108/108 verified multi-architecture files staged** (`72` extracted `natives/` binaries + `36` `collected/` packages, `allow_prior_equivalent: false`, `ASSEMBLY-PROVENANCE.json` 108/108 SHA-256 verified).
  - Independent read-only audit (`Independent M12.2 39/39 Evidence Auditor`): **PASS (0 blockers)** across all 475/475 archive checksums, 39/39 inventory, 108/108 staged files, Mach-O single-arch headers on all 6 macOS Python wheels, 0 privacy hits across 319 stage files + 1,527 tar headers + 3,091 zip entries, `gitleaks git` 0 leaks, and `0` bytes diff on `b75a98ca`.

### M12.2 Combined Multi-Architecture Packaging, Rust-Free Verification, Multi-CPython Wheel Matrix & Final Local Readiness Refresh

**Completed December 15, 2026 UTC on public repository `mehmetbahadirgungor/openfood-sdk` (`id=1497366709`, `main`, candidate `b75a98ca416cdd6f2a08734ccca20b966de5b7c2` unchanged — 0 bytes diff across all 9 production paths; USD 0.00 actual spend on free standard public GitHub-hosted runners; zero workflows dispatched on `openfood-sdk-private-archive`).**

- **Final combined 6-ABI multi-architecture packages & 6-platform Rust-free verification (`.github/workflows/m12-combined-verify.yml`, run `49614867645` at `39dc7f9` — `13/13` SUCCESS):**
  - `6/6` desktop native release builds (`linux-x64`, `linux-arm64`, `win-x64`, `win-arm64`, `osx-x64`, `osx-arm64`) assembled in `assemble-combined` into the 12 final combined multi-architecture packages across Dart (`openfood`, `openfood_off`, `openfood_usda` + Web WASM), JavaScript/TypeScript (`openfood`, `openfood-off`, `openfood-usda` + Web WASM), JVM (`openfood-jvm`, `openfood-off-jvm`, `openfood-usda-jvm`), and .NET (`OpenFood`, `OpenFood.Off`, `OpenFood.Usda`).
  - Verified **`72/72` embedded desktop native binaries** across all 12 combined archives: `24/24` Linux ELF (`EM_X86_64` / `EM_AARCH64`, max symbol version `<= GLIBC_2.34`), `24/24` single-arch macOS Mach-O (`x86_64` / `arm64`, `LC_BUILD_VERSION minos = 13.0.0`), `24/24` Windows PE32+ (`0x8664` / `0xAA64`), `12/12` byte-identical `THIRD_PARTY_NOTICES.txt`, `22/22` `M12-SHA256SUMS` & `21/21` `COMBINED-SHA256SUMS.txt` verified, `0` Gitleaks leaks.
  - **`6/6` truly Rust-free installed consumer verification (`verify-combined-consumers`):** Every desktop platform (`linux-x64`, `linux-arm64`, `win-x64`, `win-arm64`, `osx-x64`, `osx-arm64`) explicitly excluded `cargo`, `rustc`, and `rustup` from `PATH` and passed clean installed-package execution against the exact combined 6-ABI Dart (+ standalone AOT), JavaScript/TypeScript, JVM (Kotlin/Java/Maven), and .NET `10.0.405` packages.
  - Local HTTPS browser staging (`scripts/test/m12-browser-staging-local.py`) also passed directly against the CI-sealed combined Dart + npm archives (`m12-evidence-archive/sealed/m12-combined-multiarch-49614867645/{dart,javascript}`) in headless Chromium and Firefox (`crossOriginIsolated: true`, zero CSP violations, zero secret leaks, HTTP `403` second-origin rejection).
  - Durably preserved read-only at `m12-evidence-archive/sealed/m12-combined-multiarch-49614867645`.
- **Python multi-CPython ABI wheel matrix resolution (`.github/workflows/m12-python-matrix.yml` + `scripts/test/m12-python-matrix.sh`, run `49590983810` at `a573947` — `6/6` SUCCESS; strategy in [docs/m12-python-packaging-strategy.md](docs/m12-python-packaging-strategy.md)):**
  - Built, installed-wheel tested (`scripts/test/m12-installed.py python`), verified, and sealed **41/41 Python wheels** on candidate `b75a98ca` with **zero production source changes**: `29` core `openfood` wheels (`cp310`, `cp311`, `cp312`, `cp313`, `cp314` across Linux `x86_64`/`aarch64`, Windows `x64`, macOS `x86_64`/`arm64`; `cp311`–`cp314` on Windows `ARM64` where python.org never shipped a 3.10 installer) plus `12` CPython-version-independent `py3-none` provider wheels (`openfood-off`, `openfood-usda`).
  - Verified `14/14` Linux ELF `<= GLIBC_2.34`, `14/14` single-arch macOS Mach-O `minos = 13.0.0` (`0` `universal2`), `13/13` Windows PE32+ (`0x8664`/`0xAA64`), `41/41` byte-identical `THIRD_PARTY_NOTICES.txt`, `0` Gitleaks leaks, and preserved all 6 sealed stages read-only under `m12-evidence-archive/sealed/m12-python-matrix-*-49590983810`. *(Note: in `49590983810`, the `win-arm64` provenance `target` string recorded `python-matrix-win-x64` due to MSYS2 WOW64 `PROCESSOR_ARCHITECTURE`, while all 6 wheels inside were independently verified as native `0xAA64` `win_arm64.whl` on CPython `3.11–3.14` ARM64; script detection updated in `3a195d8`.)*
- **Minimum-runtime floor, coverage, security, licensing, and privacy refresh on `b75a98ca`:**
  - **Rust MSRV `1.91.0`:** `cargo +1.91.0 test --locked -p openfood-types -p openfood-core -p openfood -p openfood-provider -p openfood-off -p openfood-usda --lib` PASSED.
  - **Rust production coverage:** `cargo llvm-cov --locked` passed at **`94.25%` line coverage** (`93.04%` regions, `90.68%` functions) across the 9 core/provider/wire crates, plus **`91.00%` line coverage** on `bindings/provider-native/src/host.rs` (`6/6` native provider ABI tests passed).
  - **Browser Web API floor audit:** Confirmed `AbortSignal.any` (`packages/javascript/openfood/src/client.ts`) defines the browser floor (`Chrome 116+`, `Edge 116+`, `Firefox 124+`, `Safari 17.4+`) with zero newer APIs (`SharedArrayBuffer`, `Atomics`, `Promise.withResolvers`, `Object.groupBy`) used in production packages.
  - **Security, licensing & privacy:** `cargo audit --deny warnings` PASS (`0` vulnerabilities across 328 crates), `cargo deny --locked check` PASS (`advisories ok, bans ok, licenses ok, sources ok`), `python3 scripts/package/third-party-notices.py --check` PASS, `gitleaks git --redact --log-opts="--all"` PASS (`0` leaks), `m12-preserve-evidence.py verify`: **22 sealed stages**, `1` diagnostic bundle, **634 checksummed files** (all read-only).
- **Zero-cost public HTTPS staging blueprint & physical hardware runbooks:**
  - Added [docs/m12-public-https-staging.md](docs/m12-public-https-staging.md) (Cloudflare Pages `_headers` + Cloudflare Workers Free Tier USDA proxy blueprint; zero public deployment or credential exposure performed).
  - Added [docs/m12-physical-device-runbook.md](docs/m12-physical-device-runbook.md) (exact copy-pasteable commands for physical Android ARM64 via `m12-physical-android.sh` and physical iPhone signed Release + physical iOS Safari via `m12-flutter-ios.sh` + `m12-physical-ios-verify.sh`).
- **Independent read-only audit (`Independent M12.2 Final Readiness Auditor`):** **PASS (0 blockers, 0 defects)** after fixing 5 runbook/ledger items (confirmed `0` bytes diff on `b75a98ca`, `22/22` read-only durable stages / `634` checksummed files, `72/72` combined desktop binaries + `12/12` notices, `41/41` Python wheels including `0xAA64` win-arm64 PE32+, `actionlint` 0 issues, `7/7` inventory/workflow security tests, `0` privacy hits, `gitleaks git` 0 leaks).

### M12.2 Public HTTPS Live Browser Staging Validation (Cloudflare Free Plan, Real OFF & Real USDA)

**Completed & torn down December 18, 2026 UTC on Cloudflare Pages + Workers Free plan (USD 0.00 actual spend; zero production SDK code changes; candidate `b75a98ca416cdd6f2a08734ccca20b966de5b7c2` invariant; `USDA_API_KEY` stored exclusively as an encrypted server-side Cloudflare Worker secret and destroyed upon Worker deletion).**

- **Deployment & Security Enforcement:**
  - Built directly from CI-sealed combined 6-ABI archives (`m12-evidence-archive/sealed/m12-combined-multiarch-49614867645/{dart,javascript}`), relocating static `node_modules/` copies to `vendor/` to bypass Cloudflare Pages' automatic `node_modules/` upload exclusion (CSP import-map hash `'sha256-kJxKJiIB/bSL3IB0vUEW+Ia4pVTSM22zEfEt40n4rSg='`).
  - Verified live Cloudflare Pages `_headers` on both Origin A (`openfood-m12-staging-a.pages.dev`) and Origin B (`openfood-m12-staging-b.pages.dev`): `HTTP/2 200`, `COOP: same-origin`, `COEP: require-corp`, `CORP: same-origin`, `X-Content-Type-Options: nosniff`, `Referrer-Policy: no-referrer`, strict `CSP` (`default-src 'none'`, `'wasm-unsafe-eval'`, import-map SHA-256 hash, `connect-src 'self' https://world.openfoodfacts.net https://search.openfoodfacts.net <proxy-origin>`, `frame-ancestors 'none'`).
  - Verified live Cloudflare Worker USDA proxy (`openfood-m12-usda-proxy.openfood-sdk-staging.workers.dev`): missing `Origin` -> `403`, Origin B -> `403` (no `ACAO`), Origin A `OPTIONS` -> `204`, disallowed routes -> `404`/`404`, disallowed methods -> `405`/`405`, client credentials (`?api_key=`, `X-Api-Key`, `Authorization`, JSON `api_key`) -> `400` x4, oversized POST (`> 8 KiB`) -> `413`, live `GET /fdc/v1/food/173904` & `POST /fdc/v1/foods/search` -> `200`/`200` (`secret_leaked_in_proxy_responses: false`), and per-IP sliding-window rate limiting (`20 req / 30s`) triggering HTTP `429` (`rate_limit_exceeded`, `Retry-After: 3`) with automatic recovery to HTTP `200`.
- **All 4 Real Browsers Verified Against Real OFF (`world.openfoodfacts.net` + `search.openfoodfacts.net`) & Real USDA (`api.nal.usda.gov` via Proxy):**
  - **Live Chromium (`Chrome 159.0.8154.107`):** Origin A `PASS` JS + `PASS` Dart (`crossOriginIsolated: true`, `cspViolations: []`, `client_credential_leaks: 0`, proxy `[200, 204, 200, 200, 204, 200]`, OFF `[200 x 6]`); Origin B `FAIL` JS + `FAIL` Dart (proxy `[403, 403]`).
  - **Live Firefox (`Firefox 162.0.1`):** Origin A `PASS` JS + `PASS` Dart (`crossOriginIsolated: true`, `cspViolations: []`); Origin B `FAIL` JS + `FAIL` Dart.
  - **Live macOS Safari (`Safari 27.2`, free public GitHub Actions `macos-15`, `.github/workflows/m12-safari-live-staging.yml` run [`50238477453`](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/50238477453)):** Origin A `PASS` JS + `PASS` Dart (`crossOriginIsolated: true`, `cspViolations: []`); Origin B `FAIL` JS + `FAIL` Dart (`crossOriginIsolated: true`, `cspViolations: []`).
  - **Physical iPhone 15 Pro Safari (maintainer-verified):** Origin A `PASS` JS + `PASS` Dart; Origin B `FAIL` JS + `FAIL` Dart (expected). *(Exact iOS version string pending maintainer note; screenshots retained by maintainer.)*
- **Durable Evidence & Verified Teardown:**
  - Sealed and preserved read-only under `m12-evidence-archive/sealed/`:
    - `m12-public-https-staging-chromium-firefox`
    - `m12-public-https-staging-macos-safari-50238477453`
    - `m12-public-https-staging-ios-safari-iphone15pro`
  - `m12-preserve-evidence.py verify`: **25 sealed stages**, `1` diagnostic bundle, **644 checksummed files** (all read-only, `0` Gitleaks leaks).
  - Deleted temporary Cloudflare Worker (`openfood-m12-usda-proxy`, permanently removing encrypted `USDA_API_KEY`) and both Cloudflare Pages projects (`openfood-m12-staging-a`, `openfood-m12-staging-b`), confirmed 0 remaining Pages projects and temporary local staging artifacts removed.
  - Independent read-only audit (`Independent Public HTTPS Staging Auditor`): **PASS (0 blocking defects)** across `b75a98ca` invariance, all `25/25` read-only durable stages (`644` files), `0` privacy/secret/account-ID leaks, `7/7` inventory/workflow tests, `actionlint`, and `gitleaks` (`0` leaks).

### M12.2 Final Policy Reconciliation & M13.2 Publication Preparation (2026-12-18)

Reconciled under the maintainer's explicit 2026-12-18 `v0.1.0` release-policy decisions (preserving candidate `b75a98ca416cdd6f2a08734ccca20b966de5b7c2` invariance — 0 bytes diff across all 9 production paths — and all `25` read-only sealed stages / `644` checksummed files in `m12-evidence-archive/`):

1. **Physical Android ARM64 hardware and physical iOS native Release execution deferred to `v0.1.x`:** Removed as `v0.1.0` release blockers per maintainer approval and explicitly documented as `v0.1.0` limitations (emulator/simulator verified only; never claimed physically executed) in `README.md`, `CHANGELOG.md`, `docs/m12-platform-validation.md`, `docs/release-validation.md`, `docs/requirements-traceability-matrix.md`, `docs/implementation-roadmap.md`, and issue `#1`. *(Physical iPhone 15 Pro Safari live public HTTPS WebAssembly validation was executed and passed.)*
2. **Minimum-runtime Policy Items #2–#6 approved:** Reconciled across `README.md`, `CHANGELOG.md`, `docs/m12-platform-validation.md`, and `docs/release-validation.md` with explicit column/prose separation between empirically runtime-tested environments and declared/binary-enforced compatibility floors.
3. **M13.2 Registry Publication Plan prepared ([docs/m13-2-publication-plan.md](docs/m13-2-publication-plan.md)):** Verified live availability of all 18 package names across `crates.io` (`6/6`), `PyPI` (`3/3`), `npm` (`3/3`), `pub.dev` (`3/3`), and `NuGet` (`3/3`), verified all artifact sizes against registry limits, documented **USD 0.00** cost, required accounts/2FA/OIDC/GPG credentials, dependency-safe publication order, post-publish smoke tests, partial-failure recovery, and the two explicit pre-publication registry decisions (Maven Central `groupId` `io.github.mehmetbahadirgungor` vs `org.openfood` DNS verification, and SwiftPM tarball vs remote `.binaryTarget` Git distribution).
4. **Independent final release-readiness audit (`Independent Final M12.2 Release-Readiness Auditor`) — PASS (0 blocking defects):** Verified all 5 audit gates (candidate `b75a98ca` invariance `0` bytes diff, `25/25` read-only sealed stages / `644` checksummed files / `39/39` `SEALED_CANDIDATE`, `cargo audit` / `cargo deny` / `THIRD_PARTY_NOTICES.txt` / `actionlint` / `gitleaks` `0` leaks, full doc reconciliation & honesty across all 8 files, and sealed release package inspection across all 7 ecosystems). **M12.2 is CLOSED.**
[Targeted Linux ARM64 follow-up](docs/m12-platform-validation.md#linux-arm64-follow-up)
**M12.2 is CLOSED on candidate `b75a98ca416cdd6f2a08734ccca20b966de5b7c2`.**

### M13.2 Publication Infrastructure & Credentials Preparation (2026-12-18 — PREPARED, NOT YET PUBLISHED)

Executed autonomously under maintainer approval for publication across all seven ecosystems with **Decision A1** (`io.github.mehmetbahadirgungor`), **Decision B2** (full remote SwiftPM distribution), **USD 0.00** expenditure, and **0 bytes diff** against production candidate `b75a98ca416cdd6f2a08734ccca20b966de5b7c2`:

1. **Maven Central Decision A1 (`io.github.mehmetbahadirgungor`) regenerated, revalidated, and resealed:**
   - Updated Maven `<groupId>` from `org.openfood` to `io.github.mehmetbahadirgungor` and added Central Portal-required `<scm><developerConnection>` in `scripts/package/jvm.sh`, plus matching test coordinates in `scripts/test/jvm-packages.sh`, `scripts/test/jvm-android.sh`, `scripts/test/m12-android-stage.sh`, `packages/jvm/tests/android/{build,settings}.gradle`, and `.github/workflows/m12-combined-verify.yml`.
   - **Android A1 regeneration & resealing (`m12-evidence-archive/sealed/m13-2-android-io-github`):** Local `m12-android-stage.sh` rebuilt all 3 dual-ABI AARs + POMs (`io.github.mehmetbahadirgungor`), 4 offline Rust-free Gradle consumer APKs (`core`, `off`, `usda`, `both`), and Flutter ARM64 release APK; verified `53/53` 16 KiB ELF alignment, `DF_1_NODELETE`, `zipalign`, `apksigner`, and `THIRD_PARTY_NOTICES.txt`.
   - **Combined 6-ABI A1 regeneration & 6/6 desktop Rust-free verification (`m12-evidence-archive/sealed/m13-2-combined-multiarch-50262947451`):** GitHub Actions run [`50262947451`](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/50262947451) passed **13/13** jobs (6/6 native builds, `72/72` embedded binaries, POM `io.github.mehmetbahadirgungor` + `<developerConnection>`, and 6/6 Rust-free desktop consumers after a single `linux-x64` cancellation timing rerun).
   - **Maven Central Portal bundler (`scripts/release/prepare-maven-central.py`):** Validates all 6 JVM+Android POMs, embedded notices, generates `.md5`/`.sha1` (and optional `--sign` GPG `.asc`), and builds verified Central Portal bundle ZIPs (`openfood-maven-central-0.1.0-unsigned-dryrun.zip`, `sha256=77c59d042720703aa9fcbef38a517dc81d61a521c64123c24558a836789d622f`).
2. **SwiftPM Decision B2 (Full Remote Distribution) prepared, validated on real macOS 15 Swift 6, and resealed (`m12-evidence-archive/sealed/m13-2-swiftpm-remote-50262953061`):**
   - Added `scripts/release/prepare-swiftpm-release.py`, `scripts/test/m13-2-swiftpm-remote-verify.sh`, `scripts/release/publish-swiftpm-repos.sh` (dry-run by default), and `.github/workflows/m13-2-swiftpm-verify.yml`.
   - GitHub Actions `macos-15` run [`50262953061`](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/50262953061) passed **100%** (13m12s): verified deterministic symlink-preserving `.xcframework.zip` archives with exact `swift package compute-checksum` SHA-256 (`OpenFoodBridgeFFI`: `eb12f1d4...`, `OpenFoodOffNative`: `be349fd7...`, `OpenFoodUsdaNative`: `91139032...`), `swift package dump-package` on all 3 production remote `Package.swift` manifests, `ditto -xk` macOS `.framework` symlink & `/usr/bin/codesign --verify --strict` preservation, 5-slice Mach-O verification, and 4/4 Rust-free `.git` tag `0.1.0` consumer builds (`core`, `off`, `usda`, `both`).
3. **OIDC Release Workflow & Full 7-Ecosystem Dry-Run Staging Bundle verified:**
   - Added `.github/workflows/release-m13-2.yml` (strictly `workflow_dispatch`-only, `dry_run: true` default, top-level `permissions: { contents: read }`, SHA-pinned actions including `pypa/gh-action-pypi-publish`, `NuGet/login`, and `rust-lang/crates-io-auth-action`, gated by `environment: release-v0-1-0`). Verified live dry-run preflight on GitHub Actions run [`50262968235`](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/50262968235) (**PASS**, zero remote mutations).
   - Added `scripts/release/prepare-m13-2-bundle.py` and executed full 7-ecosystem dry-run staging (`123` distributable files, `595` text/metadata entries recursively privacy-scanned with `0` leaks, `41/41` Python wheels `RECORD`-verified, `72/72` combined binaries verified, `6/6` Cargo crates listed + `cargo publish --dry-run --locked -p openfood-types` PASS, `dart pub publish --dry-run` on `openfood` PASS with `0` errors and 1 known exact `flutter_rust_bridge: 2.13.0` ABI pin warning, npm/NuGet/Maven/SwiftPM metadata PASS).
   - Durable archive (`m12-preserve-evidence.py verify`): **28 sealed stages**, `1` diagnostic bundle, **722 checksummed files** (all read-only).
   - **Independent read-only audit (`Independent M13.2 Publication Prep Reviewer`) — PASS (0 blocking defects):** Verified candidate `b75a98ca` invariance (`0` bytes diff), all 6 sealed `io.github.mehmetbahadirgungor` POMs, exact byte-for-byte SwiftPM B2 `.xcframework.zip` checksums and remote `Package.swift` manifests, workflow security invariants, `9/9` unit tests, `28/28` durable stages (`722` files), `123`-file dry-run bundle (`0` leaks), and zero `v0.1.0` tags/releases. Three minor hardening items (`M1` dynamic username privacy scanner, `M2` `RELEASE_TAG` env-passing in `release-m13-2.yml`, `M3` deterministic loopback GPG passphrase handling in `prepare-maven-central.py`) were applied and re-verified before commit.
   - **M13.2 Account, OIDC & Credential Onboarding Completed & Verified (2026-12-23 — NOT YET PUBLISHED):**
     - **GitHub Environments (API-verified, required reviewer `mehmetbahadirgungor`, deployment branch restricted strictly to `main`):** `release-v0-1-0` (`31831570589`), `release-v0-1-0-pypi-off` (`31832822870`), `release-v0-1-0-pypi-usda` (`31832824625`).
     - **Keyless OIDC registries:** PyPI 3/3 Pending Publishers (`openfood`, `openfood-off`, `openfood-usda` mapped to the 3 package-specific environments); NuGet.org account-level Trusted Publishing active (`NUGET_USERNAME=mehmetbahadirgungor` set in `release-v0-1-0`, public profile HTTP `200`).
     - **Maven Central (`io.github.mehmetbahadirgungor`):** Namespace verified; RSA-4096 signing key `ABF4DD602B55F92D` (`A5D0C3DA7FC447ADAF3D7D24ABF4DD602B55F92D`, expires `2028-12-22`) published to `keyserver.ubuntu.com` & `keys.openpgp.org` and end-to-end `.asc` signature verified against live keyserver retrieval; `MAVEN_GPG_PRIVATE_KEY`, `MAVEN_GPG_PASSPHRASE`, `MAVEN_CENTRAL_USERNAME`, `MAVEN_CENTRAL_PASSWORD` verified present in `release-v0-1-0`.
     - **First-publish bootstrap credentials (to be revoked immediately after `0.1.0` once OIDC is bound on created packages):** `CRATES_IO_BOOTSTRAP_TOKEN` (verified email on crates.io) & `NPM_BOOTSTRAP_TOKEN` verified present in `release-v0-1-0`; `pub.dev` browser OAuth authenticated in isolated local profile (`0600`) and `dart pub publish --dry-run` verified (`0` errors, 1 expected `flutter_rust_bridge` exact ABI pin warning).
     - **Live 3-environment workflow dry-run (`release-m13-2.yml`, `dry_run=true`, run [`51255638829`](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/51255638829)):** **PASS**. All `18/18` registry package names + `3/3` SwiftPM remote repo names (`openfood-swift`, `openfood-off-swift`, `openfood-usda-swift`) re-verified **AVAILABLE** (`HTTP 404`).
   - **M13.2 Full `v0.1.0` Publication Completed & Verified Across All Seven Ecosystems (2026-12-23 / 2026-12-24 — CLOSED):**
     - **Tag & GitHub Release `v0.1.0`:** Annotated tag `v0.1.0` on `582f5e5e53f02a9e1697f7afadc92b537f514bdb`; full `--latest` release live with `94/94` verified assets (`OPENFOOD-0.1.0-SHA256SUMS.txt`).
     - **All 7/7 live registries published & clean-room verified (fresh caches, zero Rust on `PATH` for non-Rust SDKs):**
       - `crates.io` (`51404304035` + idempotent `51408156510`): `6/6` crates live & clean-room compiled/executed (`PASS`).
       - `PyPI` (`51406374699`, keyless OIDC across 3 package-specific environments): `41/41` wheels live & clean-room venv executed (`PASS`).
       - `npm` (`51411050153`, Sigstore SLSA provenance): `3/3` packages live at `latest=0.1.0` with attestations & clean-room Node 22 executed (`PASS`).
       - `pub.dev` (local OAuth, then logged out): `3/3` packages live & clean-room Dart 3.10 executed (`PASS`).
       - `NuGet.org` (`51413704670`, `NuGet/login` keyless OIDC): `3/3` packages HTTP `200` & clean-room `.NET 10.0.405` executed (`PASS`).
       - `Maven Central` (`51416451805`, GPG `ABF4DD602B55F92D`, Portal Deployment `7121df37-ca02-403e-844e-f26bf79d4905`): `6/6` `io.github.mehmetbahadirgungor` artifacts live on `repo1.maven.org`; clean-room Java 17 JVM executed (`PASS`) + `3/3` Android AARs/POMs/ASCs/sources/javadoc HTTP `200`.
       - `SwiftPM` B2 (`openfood-swift`, `openfood-off-swift`, `openfood-usda-swift` at tag `0.1.0`): live `macos-15` HTTPS clean-room smoke (`51419276796`, `codesign --verify --deep --strict`, zero Rust) (`PASS`).
     - **Credential hygiene & OIDC migration:** Local `dart pub logout` verified (`pub-credentials.json` deleted); `CRATES_IO_BOOTSTRAP_TOKEN` & `NPM_BOOTSTRAP_TOKEN` deleted from GitHub `release-v0-1-0` and revoked upstream on `crates.io` and `npmjs.com`; Trusted Publishing enabled on `crates.io`, `npm` *(note: unvalidated npm Trusted Publishers auto-expire after 48h per npm policy and will be re-bound right before the next real `v0.1.x` release — no fake `0.1.1` published)*, and `pub.dev` (alongside already-active keyless OIDC on `PyPI` and `NuGet.org`).
     - **Independent final M13.2 release audit (`Independent M13.2 Final Release Auditor`) — PASS (0 blocking defects):** Verified `b75a98ca` production candidate invariance (`0` bytes diff), doc honesty/consistency across all 4 release documents, `9/9` workflow/release unit tests, `28/28` read-only durable stages (`722` files), annotated tag `v0.1.0` -> `582f5e5e53f02a9e1697f7afadc92b537f514bdb`, `actionlint`, and `gitleaks` (`0` leaks).
     - **Production candidate invariance (`b75a98ca416cdd6f2a08734ccca20b966de5b7c2`):** `0` bytes diff preserved; `m12-preserve-evidence.py verify` (`28` sealed stages, `1` diagnostic bundle, `722` files); `gitleaks` (`0` leaks); total actual expenditure **USD 0.00**. **M13.2 is CLOSED.**

### Launch readiness documentation and demo (2026-12-25 — ON `main`, DEMO LIVE, PACKAGES NOT REPUBLISHED)

Requested by the maintainer after `v0.1.0`. No runtime logic changed. The only library
code edits are API comments, formatting and braces around one `if` body in the Dart
package. No version was bumped, and no tag, release or package was published. The
maintainer approved the push to `main` and the GitHub Pages demo on 2026-12-25.

- **Changes:** README rewrite with validation tables moved to `docs/platform-support.md`;
  corrected package guides; npm keywords; Dart examples (included by
  `scripts/package/dart.sh`) and API comments; `examples/web-demo`.
- **Published `0.1.0` packages, live requests on Linux x64:** the README and Python guide,
  JavaScript core and Open Food Facts guides, Dart guide and three Dart examples, .NET
  core guide and Kotlin guide ran successfully. The .NET provider guides compiled.
  The Java, Rust and Swift snippets were not run.
- **Repository checks:** `dart-native.sh`, `dart-packages.sh` (native archives),
  `javascript-models.sh` and the 9 release script tests passed.
- **pub.dev score, local `pana` 0.23.20:** `openfood` 130 to 160, `openfood_off` and
  `openfood_usda` 160, each out of 160.
- **Demo:** search, barcode, empty and invalid-barcode cases passed in headless Chromium,
  locally and at <https://mehmetbahadirgungor.github.io/openfood-sdk/>. Search and barcode
  passed on the live site in headless Firefox 162.0.2. Safari was not tested. The site is
  served from the `gh-pages` branch and is updated manually with `build.sh`.
- **Found:** Dart command-line programs with a host callback do not exit after `close()`,
  because the `flutter_rust_bridge` handler port stays open. Reproduced with the published
  `0.1.0` package and documented as a known issue. The runtime fix is open.
- **Remaining gates:** maintainer approval to publish a `0.1.1`.
  `release-m13-2.yml` is pinned to `0.1.0` and its preflight rejects any change under
  `packages/`, so `0.1.1` needs an updated release workflow and new candidate builds.

### `0.1.1` preparation (2026-12-25 — IN PROGRESS, NOT PUBLISHED)

- **Fixed:** Dart programs with host callbacks now exit on their own. The binding uses a
  callback port with `keepIsolateAlive = false`; pending operations keep their own ports.
  The new process test passes for closed and open clients, and fails with the old setting.
  `dart-native.sh` passed 22 tests. `dart-packages.sh --web` passed.
- **Found:** the published `0.1.0` pub.dev packages do not work in Flutter apps. A clean
  Linux release app failed at startup with `Failed to load dynamic library`. A clean
  Android ARM64 release APK contained no OpenFood library. iOS was not run, but the
  packages contain no iOS library. Earlier Flutter validation copied the libraries by hand.
- **Decision:** on 2026-12-25 the maintainer approved build hooks for `0.1.1`. Consumers
  must use `dart build cli` instead of `dart compile exe`. The packages depend on `hooks`
  and `code_assets` (`>=1.0.0 <3.0.0`).
- **Scope:** only the three Dart packages move to `0.1.1`. No Rust source changed since
  the `0.1.0` candidate.
- **Implementation:** each package has a `hook/build.dart`. `scripts/package/dart-android.sh`
  and `dart-ios.sh` build the mobile libraries. The loader finds libraries in Flutter
  bundles, `dart build` bundles and `flutter test`. On Android it asks the linker for a
  provider's absolute path, because the Rust host accepts no relative path.
- **Clean Flutter app, no native setup (`scripts/test/flutter-bundle.sh`):**
  - Linux x64 release app and `flutter test` passed on Flutter 3.38.10 and 3.50.0-0.3.pre.
  - Android passed on emulators: API 36 as x64 and as translated ARM64, API 24 as x64.
    A live barcode lookup passed on API 36 x64. No physical device was used.
  - The first Android run failed with `invalid_request`, which led to the linker lookup.
- **Dart archives:** `dart-packages.sh` passed on Dart 3.10.0 and 3.15.0-122.0.dev. The
  `--flutter` run also passed Web in Chromium and Firefox. The oldest allowed `hooks` and
  `code_assets` 1.0.0 passed on Dart 3.10.0.
- **Other checks:** `dart-native.sh` 22 tests, `dart-browser.sh`, `m12-apple-test.sh`,
  `flutter-android-release.sh` and the 9 release script tests passed. `pana` 0.23.20 scored
  `openfood` 160/160. The publish dry run reports one expected warning about the exact
  `flutter_rust_bridge` pin. These local archives reuse the published `0.1.0` libraries for
  Windows, macOS and Linux ARM64.
- **`m12-apple-test.sh`** failed before this work, because its fixtures used the `0.1.0`
  candidate and `packages/` has changed since. They now use the current commit. The
  checks in the tested scripts are unchanged.
- **Workflows:** `m12-combined-verify.yml` also builds the mobile libraries, checks clean
  Flutter apps on iOS, macOS and Windows, and accepts `release/*` branches. It has no
  secrets and does not publish. `release-m13-2.yml` accepts only the pub.dev target for
  `0.1.1`, and unpacks outside the checkout because `pub` skips ignored files.
- **Hosted verification:** `m12-combined-verify.yml` run
  [51825020156](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/51825020156)
  on `99ca2b8` passed 21/21 jobs, on standard runners of the public repository.
  - Clean Flutter apps ran on Windows x64, macOS ARM64 (both 3.50.4) and the iOS simulator
    (3.38.10 and 3.50.4). The iOS device app was built and contains the libraries, but was
    not run.
  - The Dart, JavaScript, JVM and .NET consumers passed on all six desktop platforms.
  - An earlier run, 51824576849, failed because `dart-ios.sh` expected iOS 13.0 for the
    ARM64 simulator, where the linker sets 14.0. The expected value was corrected.
- **Release archives from that run:** the checksums match, the package sources match the
  commit, and the Linux app and publish dry run passed. SHA-256:
  - `openfood-0.1.1.tar.gz`: `692b7545bc99a729aa7dd0a3dc807a87f88200c9f581a5c158b91a230e61b469`
  - `openfood_off-0.1.1.tar.gz`: `c92e35f02922750f4606f2084297a91cf6f16954ada015c9ab3861c74608d97f`
  - `openfood_usda-0.1.1.tar.gz`: `ff2323a99c8cb230566810d84fbb2ef1ab920d435e9adf42d40b4624b3eb211d`
- **Physical Android verification (2026-12-26):** Clean release APK built from the
  hosted `0.1.1` Dart archives (`scripts/test/flutter-bundle.sh android`) passed on a
  physical Redmi Note 8 Pro (Android 14, API 34, ARM64):
  - Bundled `openfood`, `openfood_off`, `openfood_usda` and custom Dart provider passed
    without native setup (`PASS Flutter app with OpenFood build hooks`).
  - Live HTTPS Open Food Facts barcode lookup (`3017620422003`, `DataProfile.nutrition`)
    passed (`Nutella`, `539.0` kcal).
  - `zipalign -c -P 16 4` passed for 16 KiB page alignment.
- **Remaining gates:** maintainer approved merge, tag, GitHub Release and pub.dev
  publication on 2026-12-26. Physical iOS device runtime check stays deferred.

## Hosted validation and recovery

Local preparation consumed zero hosted CI minutes. External Linux ARM64,
Windows x64, Windows ARM64, Intel macOS, and Codemagic macOS ARM64 runner usage
is recorded above.
The bounded native provider checks are recorded under M04. Recheck hosted
allowances immediately before any dispatch. Resume by inspecting Git status
and history and reading `AGENTS.md` and this ledger.
