# OpenFood SDK Changelog

All notable changes to OpenFood SDK are documented in this file.
Versioning follows [SemVer 2.0.0](https://semver.org/) (with canonical PEP 440
`0.1.0b1` mapping for Python prerelease packages; see
[Beta Release Manifest](docs/m12-beta-release-manifest.md)).

## [0.1.0-beta.1] — Public Beta Candidate (M12.1 Ready; Pending M13.1 Approval)

Staged public beta milestone based on verified production candidate
`b75a98ca416cdd6f2a08734ccca20b966de5b7c2` on `main` (cryptographically
source-equivalent to immutable pre-rewrite evidence candidate
`889102a62f838f32af3b6c6c3d2f483ca69e2be6` across all 9 production paths). Full
`0.1.0` multi-platform, physical-device, and public live-staging certification
continues under M12.2 before M13.2 (`0.1.0`).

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

### Known Beta Limitations (Deferred to M12.2 / `0.1.0`)

- Durable `889102a` sealed artifact coverage is currently **13/39** slices (Linux `x86_64` all 7 SDKs + Cargo + Web WASM, Linux ARM64 `.NET 10.0.405` & `Swift 6.0.3`, Android AARs & Flutter ARM64 APK); the remaining 26/39 single-candidate slices (Apple ARM64/XCFramework, Intel `x86_64`, Windows `x64`/`ARM64`, remaining Linux ARM64) are scheduled on free public GitHub runners + Codemagic M2 in M12.2.
- Physical Android ARM64 hardware execution, physical iPhone signed Release + iOS Safari, `x86_64` iOS simulator runtime execution, public HTTPS live browser staging, and minimum-runtime Policy Items #2–#6 sign-offs remain M12.2 gates prior to `0.1.0`.
- Python `openfood` wheels are currently CPython-ABI-specific (`cp310`, `cp311` on `win_arm64`); multi-CPython ABI wheel policy and Intel macOS provider wheel tag (`macosx_15_0` vs `macosx_13_0`) alignment are tracked in M12.2.
