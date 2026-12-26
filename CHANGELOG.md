# OpenFood SDK Changelog

All notable changes to OpenFood SDK are documented in this file.
Versioning follows [SemVer 2.0.0](https://semver.org/) (with canonical PEP 440
`0.1.0b1` mapping for Python prerelease packages; see
[Beta Release Manifest](docs/m12-beta-release-manifest.md)).

## [Unreleased]

## [0.1.1] — Dart and Flutter Release (2026-12-26)

Dart packages `0.1.1` (`openfood`, `openfood_off`, `openfood_usda`). The other
ecosystems stay at `0.1.0`.

### Added

- The Dart packages include Android and iOS libraries, and build hooks that bundle the
  native libraries with Flutter apps and `dart build` programs.
- A static browser demo in `examples/web-demo` that searches live Open Food Facts
  data together with an offline USDA sample.
- Examples and wider API documentation for the three Dart packages.
- npm search keywords for the three JavaScript packages.

### Changed

- The README now starts with what the SDK does and a runnable example. The
  validation tables moved to `docs/platform-support.md`.
- The package guides show installation from the public registries, and state that
  nutrition values require the nutrition profile.
- Dart command-line programs must be compiled with `dart build cli`. Dart does not support
  `dart compile exe` for packages with build hooks.

### Fixed

- The `0.1.0` pub.dev packages did not work in Flutter apps, because Flutter did not
  bundle their native libraries.
- The Kotlin and Java guide listed the unpublished Maven group `org.openfood`. The
  published group is `io.github.mehmetbahadirgungor`.
- Dart command-line programs that registered a `FoodProvider` or ranker written in
  Dart never exited, even after the client was closed.

## [0.1.0] — Full Multi-Ecosystem Release (M13.2 Published 2026-12-23)

Production candidate `b75a98ca416cdd6f2a08734ccca20b966de5b7c2` on `main`
(cryptographically source-equivalent to immutable pre-rewrite evidence SHA
`889102a62f838f32af3b6c6c3d2f483ca69e2be6` across all 9 production paths),
tagged `v0.1.0` and published across **GitHub Releases** (`94` checksummed assets)
and all **seven ecosystems** (`crates.io`, `PyPI`, `npm` with Sigstore SLSA
provenance, `pub.dev`, `NuGet.org`, `Maven Central` under
`io.github.mehmetbahadirgungor`, and remote `SwiftPM` repositories
`openfood-swift`, `openfood-off-swift`, `openfood-usda-swift`), with clean-room
live install verification passing across all 7/7 ecosystems (see
[M13.2 Publication Record](docs/m13-2-publication-plan.md)).

### Verified for `0.1.0` (M12.2 Completion)

- **Complete 39/39 multi-architecture artifact matrix (`108/108` staged files):** All 6 desktop ABIs (`linux-x64`, `linux-arm64`, `win-x64`, `win-arm64`, `osx-x64`, `osx-arm64`), 5-slice Apple XCFrameworks, `arm64` & `x86_64` iOS Simulators, Android AARs (`arm64-v8a` & `x86_64`, 53/53 16 KiB ELF aligned), and Browser WASM sealed and preserved read-only (`25` sealed stages, `644` checksummed files).
- **Final combined 6-ABI packages & 6/6 truly Rust-free verification (`m12-combined-verify.yml` run `49614867645`, 13/13 PASS):** Assembled all 12 combined packages across Dart (+ Web WASM), JavaScript/TypeScript (+ Web WASM), JVM, and .NET with `72/72` embedded desktop native binaries verified (`24/24` Linux ELF `<= GLIBC_2.34`, `24/24` single-arch macOS Mach-O `minos 13.0.0`, `24/24` Windows PE32+ `0x8664`/`0xAA64`, `12/12` `THIRD_PARTY_NOTICES.txt`) and verified clean Rust-free consumer execution across all 6 desktop runners.
- **Complete multi-CPython wheel matrix (`m12-python-matrix.yml` run `49590983810`, 6/6 PASS):** Built, clean-venv tested, and sealed **41/41 Python wheels** (`29` core `openfood` wheels covering CPython `3.10`–`3.14` on Linux `x86_64`/`aarch64`, Windows `x64`, macOS `x86_64`/`arm64` and CPython `3.11`–`3.14` on Windows `ARM64`, plus `12` CPython-independent `py3-none` provider wheels; single-arch `macosx_13_0_<arch>` `minos 13.0` on macOS).
- **Live public HTTPS browser staging verified across all 4 browser families (Cloudflare Pages + Workers Free plan, real OFF & proxied USDA, USD 0):** Verified Chromium `159`, Firefox `162`, genuine macOS Safari `27.2` (run `50238477453`), and physical iPhone 15 Pro Safari (`Origin A` `PASS/PASS`, `Origin B` `FAIL/FAIL`, `crossOriginIsolated: true`, strict `COOP`/`COEP`/`CORP`/`CSP`/`CORS`, client credential refusal `400`, origin refusal `403`, route/method/size restrictions `404`/`405`/`413`, server-side encrypted `USDA_API_KEY`, and HTTP `429` rate limiting + recovery). Temporary Cloudflare staging resources were deleted and verified torn down immediately after validation.
- **Refreshed MSRV, coverage, security, license & privacy gates:** Rust `1.91.0` MSRV passed; Rust production line coverage `94.25%` across 9 core/provider/wire crates + `91.00%` on `bindings/provider-native/src/host.rs`; `cargo audit --deny warnings` (0 vulnerabilities across 328 crates), `cargo deny --locked check`, `third-party-notices.py --check`, and `gitleaks git` (0 leaks) all passed.

### Known `0.1.0` Limitations & Deferred `0.1.x` Validation

- **Physical Android ARM64 and physical iOS native Release execution deferred to `0.1.x`:** Approved by maintainer release policy for `0.1.0`. Android (`API 24` & `API 36`) and iOS (`arm64` & `x86_64` SwiftPM + Flutter `arm64`) native binaries are emulator/simulator-verified only in `0.1.0` (physical iPhone 15 Pro **Safari** WebAssembly was verified live). Physical device runbooks remain ready in `docs/m12-physical-device-runbook.md`.
- **Empirically tested vs declared compatibility floors (Policy Items #2–#6 approved):**
  - *Linux:* Empirically tested on `glibc 2.34` (`manylinux_2_34` containers) and Ubuntu `24.04` / Arch Linux; `musl`/Alpine is unsupported in `0.1.0`.
  - *Windows:* Empirically tested on Windows Server `2025` (`x64`) and Windows `11` (`ARM64`). Consumer Windows `10`/`11` `x64` and Server `2022` are ABI-inferred, not directly runtime-tested. All Windows native binaries require the Microsoft VC++ v14 Redistributable (`VCRUNTIME140.dll`). Windows ARM64 Python wheels support CPython `>=3.11` (python.org never shipped a CPython `3.10` ARM64 installer).
  - *Apple:* Empirically tested on `macOS 15` (`x86_64` & `arm64`) and `iOS Simulator` (`arm64` & `x86_64`). `macOS 13`/`14` and `iOS 16` floors are binary-enforced via `LC_BUILD_VERSION` (`minos 13.0` / `16.0`), not directly runtime-tested on those older OS releases.
  - *Browsers:* Empirically tested on Chromium `159`, Firefox `162`, macOS Safari `27.2`, and physical iPhone 15 Pro Safari. Minimum browser floors (`Chrome/Edge >=116`, `Firefox >=124`, `Safari / iOS Safari >=17.4`) are API-inferred from `AbortSignal.any`; COOP/COEP is optional and verified compatible.
### Published `v0.1.0` Channels & Clean-Room Verification (M13.2)

- All 7 registries published and verified via clean-room installs on 2026-12-23/24 (`crates.io` 6/6, `PyPI` 41/41 wheels via keyless OIDC, `npm` 3/3 with Sigstore SLSA provenance, `pub.dev` 3/3, `NuGet.org` 3/3 via keyless OIDC, `Maven Central` 6/6 GPG-signed JVM + Android artifacts under `io.github.mehmetbahadirgungor`, and `SwiftPM` 3/3 remote repositories + `v0.1.0` `.xcframework.zip` assets verified on `macos-15` run `51419276796`).
- All temporary first-publish bootstrap tokens have been revoked and OIDC Trusted Publishing configured for future `0.1.x+` releases (see `docs/m13-2-publication-plan.md` for npm's 48-hour unvalidated Trusted Publisher note).

---

## [0.1.0-beta.1] — Public Beta Release (M13.1 Published 2026-12-15)

Staged public beta milestone based on verified production candidate
`b75a98ca416cdd6f2a08734ccca20b966de5b7c2` on `main` (cryptographically
source-equivalent to immutable pre-rewrite evidence candidate
`889102a62f838f32af3b6c6c3d2f483ca69e2be6` across all 9 production paths).

### Added

- **Shared Rust core & official providers (`M01`–`M05`):**
  - Common food, nutrition, unit, query, error, and provenance models (`openfood-types`, `openfood-provider`, `openfood-core`, `openfood`)
  - Async provider routing, bounded in-memory LRU caching, retry, timeout, configurable fallback (`FR-028`), circuit breaker half-open recovery, rate limiting, cancellation, deduplication, custom ranking, and localization
  - Independent Open Food Facts (`openfood-off`, ODbL provenance) and USDA FoodData Central (`openfood-usda`, CC0 1.0 provenance, header-based credential isolation) provider adapters
  - Native (`reqwest`/`rustls`) and browser (`Fetch`/WASM) HTTPS transports with zero telemetry
- **Six host-language SDKs (`M06`–`M11`):**
  - **Dart / Flutter:** Flutter Rust Bridge native & WebAssembly packages plus standalone Flutter Pantry example app
  - **Python:** PyO3 `asyncio` core package (`openfood`) and independent C-ABI provider wheels (`openfood-off`, `openfood-usda`)
  - **JavaScript / TypeScript:** NAPI-RS Node.js addon, `wasm-bindgen` browser module, and independent native/WASM provider packages
  - **Swift:** UniFFI typed Swift 6 client with Apple 5-slice XCFrameworks (`macOS`, `iOS`, `iOS Simulator`) and Linux `x86_64`/`aarch64` SwiftPM packages
  - **Kotlin / Java (JVM & Android):** UniFFI JVM packages (JNA) and Android AAR packages (`minSdk 24`, `arm64-v8a` & `x86_64`, 16 KiB ELF page alignment)
  - **C# / .NET:** P/Invoke C ABI bindings and multi-RID NuGet packages targeting `.NET 10.0`
- **Cross-language verification & release infrastructure (`M12.1`):**
  - Shared offline ephemeral-TLS cross-language compatibility suite across all seven ecosystems
  - Multi-platform release benchmarks, fuzzing (`common_model`, `off_parser`, `usda_parser`, `wire_codec`), `cargo audit` / `cargo deny`, and `THIRD_PARTY_NOTICES.txt` bundling across all seven ecosystems
  - Durable git-ignored evidence preservation (`m12-preserve-evidence.py`) and multi-architecture assembly inventory (`m12-assemble-inventory.py`)

### Fixed (Pre-Beta Hardening)

- **Android API 24 native library unloading crash (`889102a`):** Prevented Android 7.0 (API 24) Bionic `pthread_key_clean_all()` `SIGSEGV` after provider `dlclose()` via Android-scoped `RTLD_NODELETE` in `openfood-provider-native` and defense-in-depth `-Wl,-z,nodelete` (`DF_1_NODELETE`) on Android `.so` builds; verified `5/5` on API 24 and `4/4` on API 36 with bounded repeated load/close `VmRSS`.
- **Python interpreter shutdown race (`77a7600`):** Eliminated native runtime finalization crash during CPython exit; verified across 6,000 CPython 3.10.22 and 600 CPython 3.15.3 shutdown subprocesses with zero crashes or hangs.
- **Darwin Swift compatibility stack overflow (`39cd058`):** Switched Darwin compatibility builds to production-equivalent `--release` profile and added constrained-stack (`512 KiB` / `256 KiB`) regressions; verified on both Apple Silicon and native Intel `x86_64`.
- **Pre-release security & ABI audit remediation:** Enforced bounded wire framing, `catch_unwind` ABI guards, cache byte bounds, and cross-SDK model/error parity across all seven ecosystems.

### Historical Beta Limitations (Resolved in `0.1.0` above unless noted under `0.1.0` Known Limitations)

- `v0.1.0-beta.1` shipped initially with 13/39 sealed slices as a GitHub Prerelease; all 39/39 slices, 12 combined 6-ABI packages, 41 Python wheels, and 4-browser live public HTTPS staging were completed in M12.2 above.
