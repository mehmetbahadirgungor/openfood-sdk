# OpenFood SDK

OpenFood is a provider-independent, asynchronous food and nutrition SDK with a
shared Rust core and idiomatic bindings for seven ecosystems: **Rust**,
**Dart/Flutter**, **Python**, **JavaScript/TypeScript** (Node.js & Browser WASM),
**Swift**, **Kotlin/Java** (JVM & Android), and **C#/.NET**.

> **Status: Public Beta (`v0.1.0-beta.1`, M13.1 Published; M12.2 In Progress)**
> OpenFood SDK `v0.1.0-beta.1` is published as a
> [GitHub Prerelease](https://github.com/mehmetbahadirgungor/openfood-sdk/releases/tag/v0.1.0-beta.1)
> (`M13.1`), while full multi-platform, physical-device, and live-staging
> certification continues under **M12.2**
> ([#1](https://github.com/mehmetbahadirgungor/openfood-sdk/issues/1)) prior to
> **M13.2 (`v0.1.0`)**. Package registry publication (`crates.io`, `npm`,
> `PyPI`, `pub.dev`, `Maven Central`, `NuGet`, `SwiftPM`) is deferred until
> M12.2 / M13.2 approval. See the
> [Beta Release Manifest](docs/m12-beta-release-manifest.md) for verified
> pre-release bundles, checksums, and deferred `0.1.0` gates.

## Key principles

- **Shared Rust core, idiomatic host APIs:** Normalization, nutrient unit
  conversion, deduplication, ranking, caching, resilience (timeout, retry,
  fallback, circuit breaker, rate limiting, cancellation), and localization live
  once in Rust.
- **Independently installable providers:** `openfood` has zero compile-time
  dependency on any concrete food database. Official adapters (`openfood-off` for
  Open Food Facts and `openfood-usda` for USDA FoodData Central) and custom
  host-language providers install and load independently.
- **Data fidelity & provenance:** Preserves source attribution, valid units and
  reference bases, missing-versus-zero semantics, and provider license metadata
  without fabricating nutrition values or silently merging conflicting records.
- **No central service or telemetry:** Direct HTTPS requests from consumer
  runtimes (or consumer-managed browser relays for confidential API keys), zero
  tracking, and dual-licensed under `MIT OR Apache-2.0`.

## Ecosystems & installation

Registry publication occurs in **M13.1** (beta, if separately authorized) and
**M13.2** (full `0.1.0`). Until publication, build or install directly from a
source checkout or verified pre-release candidate archives (see each ecosystem's
API guide and [Beta Release Manifest](docs/m12-beta-release-manifest.md)):

| Ecosystem | Core & official provider packages | Runtime floor (manifest) | Guide & offline example |
| --- | --- | --- | --- |
| **Rust** | `openfood`, `openfood-off`, `openfood-usda` (`openfood-types`, `openfood-provider`, `openfood-core`) | Rust `1.91+` (MSRV) | [Rust API guide](crates/openfood/README.md) · `cargo run --manifest-path examples/rust/Cargo.toml` |
| **Dart / Flutter** | `openfood`, `openfood_off`, `openfood_usda` | Dart `>=3.10.0` (Flutter example `>=3.47.0` / Dart `>=3.13.0`) | [Dart API guide](packages/dart/openfood/README.md) · [Flutter Pantry app](examples/flutter/README.md) |
| **Python** | `openfood`, `openfood-off`, `openfood-usda` | CPython `>=3.10` (`>=3.11` on Windows ARM64) | [Python API guide](packages/python/openfood/README.md) |
| **JavaScript / TypeScript** | `openfood`, `openfood-off`, `openfood-usda` | Node.js `>=22` · Browser WASM (`AbortSignal.any`: Chrome/Edge `116+`, Firefox `124+`, Safari `17.4+`) | [JavaScript API guide](packages/javascript/openfood/README.md) |
| **Swift** | `openfood`, `openfood-off`, `openfood-usda` | Swift tools `6.0+` (`macOS 13+`, `iOS 16+` targets; Linux `x86_64` & `aarch64`) | [Swift API guide](packages/swift/openfood/README.md) |
| **Kotlin / Java (JVM & Android)** | `openfood-jvm`, `openfood-off-jvm`, `openfood-usda-jvm` · `openfood-android`, `openfood-off-android`, `openfood-usda-android` | JVM `17+` · Android API `24+` (`arm64-v8a`, `x86_64`) | [JVM & Android guide](packages/jvm/README.md) |
| **C# / .NET** | `OpenFood`, `OpenFood.Off`, `OpenFood.Usda` | `.NET 10.0` | [.NET API guide](packages/dotnet/OpenFood/README.md) |

## Transparent platform support & validation matrix

OpenFood tracks **sealed candidate `b75a98c` artifacts** (cryptographically
source-equivalent to immutable pre-rewrite evidence SHA `889102a` across all 9
production paths; see [M13.1 Transition Plan](docs/m13-1-transition-plan.md)),
**prior invariant candidate `77a7600` runtime validation**, and **deferred M12.2
full-`0.1.0` gates** separately without conflating them:

| Platform / Target | `b75a98c` (`889102a`) Sealed Matrix Status (M12.2) | Validation Evidence & Remaining M12.2 Gates |
| --- | --- | --- |
| **Linux `x86_64` GNU (`glibc >= 2.34`)** | **Verified & sealed (all 7 SDKs, 33 artifacts)** | All 7 ecosystems, 7-SDK compat & benchmarks, 18/18 `EM_X86_64 <= GLIBC_2.34` ELFs, `manylinux_2_34` Docker `37/37` PASS. |
| **Linux ARM64 GNU (`glibc >= 2.34`)** | **Verified & sealed (all 7 SDKs, `49482926090` + `49306942106`)** | All 7 ecosystems (`Dart`, `Python`, `JS/TS`, `JVM`, `.NET 10.0.405`, `Swift 6.0.3`, `Rust`), compat, benchmarks & `glibc 2.34` QEMU `37/37` PASS. |
| **Android (API `24+`, `arm64-v8a` & `x86_64`)** | **Verified & sealed (3 AARs, 4 JVM APKs, Flutter ARM64 APK)** | API 24 (`5/5`, `RTLD_NODELETE` + `DF_1_NODELETE`) & API 36 (`4/4`) emulator PASS, 53/53 16 KiB ELF aligned. **Physical Android ARM64 hardware execution open in M12.2.** |
| **Windows `x64` & Windows ARM64** | **Verified & sealed (all 6 SDKs each: `49482933049` & `49482939565`)** | All 6 applicable SDKs validated natively on `windows-2025` (`CPython 3.10.11`, `.NET 10.0.405`) & `windows-11-arm` (`CPython 3.11.9`, `.NET 10.0.405`); `VCRUNTIME140.dll` required. |
| **macOS ARM64 & iOS ARM64 Simulator** | **Verified & sealed (`49505385199`, `49482966072`, `49581489443`)** | All 7 SDKs, 5-slice Apple XCFrameworks, SwiftPM & Flutter `3.47.9` ARM64 iOS Simulators (`minos 16.0`), `macosx_13_0_arm64` Python wheels (`minos 13.0`), compat & benchmarks PASS. **Physical iPhone signed Release + iOS Safari open in M12.2.** |
| **macOS `x86_64` (Intel) & `x86_64` iOS Simulator** | **Verified & sealed (`49482946134`, `49482952447`, `49581500480`)** | All 7 SDKs, 5-slice XCFrameworks, native `x86_64` SwiftPM iOS Simulator (`minos 16.0`, all 4 configs), `macosx_13_0_x86_64` Python wheels (`minos 13.0`), 7-SDK compat & benchmarks PASS. |
| **Browser WASM (JS/TS & Dart Web)** | **Verified & sealed (`49482972846` Safari 27.2 + Chromium/Firefox)** | Offline Chromium, Firefox, genuine Safari `27.2` + local HTTPS staging (CSP/COOP/COEP/CORS) PASS. **Public HTTPS live staging & physical iOS Safari open in M12.2.** |

For full details, see [Beta Release Manifest](docs/m12-beta-release-manifest.md),
[External Platform Validation Plan](docs/m12-platform-validation.md), and
[Release Validation Report](docs/release-validation.md).

## Local development

Install Rust via [rustup](https://rustup.rs/) (`rust-toolchain.toml` selects the
pinned toolchain and components) and run the core verification suite:

```bash
bash scripts/test/rust.sh
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for per-ecosystem test commands,
[SECURITY.md](SECURITY.md) for private vulnerability reporting,
[CHANGELOG.md](CHANGELOG.md) for release notes, and the
[Implementation Roadmap](docs/implementation-roadmap.md) for `M12.1` / `M13.1` /
`M12.2` / `M13.2` milestones.

## Licensing & provider data terms

- **SDK source code:** Dual-licensed under [MIT](LICENSE-MIT) or
  [Apache-2.0](LICENSE-APACHE) (`MIT OR Apache-2.0`). Third-party dependency
  notices are tracked in [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt).
- **Provider data:** The SDK license does not override upstream food-database
  terms (for example, Open Food Facts database content under ODbL and product
  images under separate terms, or USDA FoodData Central under CC0 1.0). See
  [Security and License Compliance](docs/security-license-compliance.md).
