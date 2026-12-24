# OpenFood SDK

OpenFood is a provider-independent, asynchronous food and nutrition SDK with a
shared Rust core and idiomatic bindings for seven ecosystems: **Rust**,
**Dart/Flutter**, **Python**, **JavaScript/TypeScript** (Node.js & Browser WASM),
**Swift**, **Kotlin/Java** (JVM & Android), and **C#/.NET**.

> **Status: `v0.1.0` Published Across All Seven Ecosystems (`M13.2` Complete — 2026-12-23)**
> OpenFood SDK **`v0.1.0`** is published on
> [GitHub Releases](https://github.com/mehmetbahadirgungor/openfood-sdk/releases/tag/v0.1.0)
> (`94` checksummed assets) and across all seven native package channels:
> **crates.io**, **PyPI**, **npm** (with Sigstore SLSA provenance), **pub.dev**,
> **NuGet.org**, **Maven Central** (`io.github.mehmetbahadirgungor`), and
> **SwiftPM** (`openfood-swift`, `openfood-off-swift`, `openfood-usda-swift`),
> built from production candidate `b75a98ca416cdd6f2a08734ccca20b966de5b7c2` and
> verified via clean-room installs directly from every live registry.
> Physical Android ARM64 and physical iOS native Release execution remain
> deferred to `v0.1.x` as documented below.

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

Install `v0.1.0` directly from your ecosystem's official package registry, or
download verified release archives and `OPENFOOD-0.1.0-SHA256SUMS.txt` from
[GitHub Release `v0.1.0`](https://github.com/mehmetbahadirgungor/openfood-sdk/releases/tag/v0.1.0)
(see [M13.2 Publication Record](docs/m13-2-publication-plan.md)):

| Ecosystem | Live `0.1.0` Registry / Install | Declared compatibility floor | Empirically tested runtimes (candidate `b75a98c`) | Guide & offline example |
| --- | --- | --- | --- | --- |
| **Rust** | [`crates.io`](https://crates.io/crates/openfood): `openfood`, `openfood-off`, `openfood-usda` (`openfood-types`, `openfood-provider`, `openfood-core`) | Rust `1.91+` (MSRV) | Rust `1.91.0` (MSRV) & `1.96.0` across Linux, Windows, macOS, WASM | [Rust API guide](crates/openfood/README.md) · `cargo run --manifest-path examples/rust/Cargo.toml` |
| **Dart / Flutter** | [`pub.dev`](https://pub.dev/packages/openfood): `openfood`, `openfood_off`, `openfood_usda` | Dart `>=3.10.0` (Flutter example `>=3.47.0` / Dart `>=3.13.0`) | Dart `3.10.0` (VM, AOT, Web WASM) across all 6 desktop ABIs; Flutter `3.47.9` (widget tests, Android ARM64 build, iOS ARM64 simulator) | [Dart API guide](packages/dart/openfood/README.md) · [Flutter Pantry app](examples/flutter/README.md) |
| **Python** | [`PyPI`](https://pypi.org/project/openfood/): `openfood`, `openfood-off`, `openfood-usda` (`41` wheels) | CPython `>=3.10` (`>=3.11` on Windows ARM64) | 41 wheels tested in clean venvs: CPython `3.10`–`3.14` on Linux `x86_64`/`aarch64`, Windows `x64`, macOS `x86_64`/`arm64`; CPython `3.11`–`3.14` on Windows `ARM64` | [Python API guide](packages/python/openfood/README.md) |
| **JavaScript / TypeScript** | [`npm`](https://www.npmjs.com/package/openfood): `openfood`, `openfood-off`, `openfood-usda` (Sigstore SLSA provenance) | Node.js `>=22` · Browser WASM (`AbortSignal.any`: Chrome/Edge `>=116`, Firefox `>=124`, Safari / iOS Safari `>=17.4`) | Node.js `22.0.0` across all 6 desktop ABIs; Chromium `159`, Firefox `162`, macOS Safari `27.2`, physical iPhone 15 Pro Safari | [JavaScript API guide](packages/javascript/openfood/README.md) |
| **Swift** | SwiftPM: [`openfood-swift`](https://github.com/mehmetbahadirgungor/openfood-swift), [`openfood-off-swift`](https://github.com/mehmetbahadirgungor/openfood-off-swift), [`openfood-usda-swift`](https://github.com/mehmetbahadirgungor/openfood-usda-swift) (`0.1.0`) | Swift tools `6.0+` (`macOS 13+`, `iOS 16+` remote XCFramework binary targets; Linux `x86_64` & `aarch64` tarballs) | Swift `6.0.3` (Linux `aarch64`), Swift `6.4.3` (Linux `x86_64`), Xcode/Swift `6.x` (macOS `x86_64` & `arm64`, `x86_64` & `arm64` iOS Simulators, live remote HTTPS smoke `51419276796`) | [Swift API guide](packages/swift/openfood/README.md) |
| **Kotlin / Java (JVM & Android)** | [Maven Central](https://central.sonatype.com/namespace/io.github.mehmetbahadirgungor): `io.github.mehmetbahadirgungor:openfood-{jvm,android}`, `openfood-off-{jvm,android}`, `openfood-usda-{jvm,android}` | JVM `17+` · Android API `24+` (`arm64-v8a`, `x86_64`, 16 KiB ELF aligned) | Microsoft JDK `17` + Kotlin `2.2.21` + JNA `5.17.0` across all 6 desktop ABIs (`50262947451`); Android API `24` & API `36` emulators + `io.github.mehmetbahadirgungor` dual-ABI AARs | [JVM & Android guide](packages/jvm/README.md) |
| **C# / .NET** | [`NuGet.org`](https://www.nuget.org/packages/OpenFood): `OpenFood`, `OpenFood.Off`, `OpenFood.Usda` | `.NET 10.0` | Exact `.NET SDK 10.0.405` across all 6 desktop ABIs | [.NET API guide](packages/dotnet/OpenFood/README.md) |

## Transparent platform support & validation matrix

OpenFood explicitly distinguishes **empirically runtime-tested environments**
from **declared or binary-enforced compatibility floors** (Policy Items #2–#6)
and **deferred `v0.1.x` physical-device checks**. Never assume an untested
older OS or physical mobile device was runtime-executed.

| Platform / Target | Declared / Binary-Enforced Floor | Empirically Tested Environment (`b75a98c` / equivalent `889102a`) | Status & Explicit `v0.1.0` Limitations |
| --- | --- | --- | --- |
| **Linux `x86_64` GNU** | `glibc >= 2.34` GNU (`readelf` verified `<= GLIBC_2.34`) | Arch Linux host (`b75a98c`), Ubuntu `24.04` (combined Rust-free `49614867645`, Python `3.10–3.14` `49590983810`), digest-pinned `manylinux_2_34_x86_64` Docker (`glibc 2.34`, `37/37` Python tests) | **Verified (all 7 SDKs).** `musl`/Alpine Linux is out of scope for `v0.1.0`. |
| **Linux ARM64 GNU** | `glibc >= 2.34` GNU (`readelf` verified `<= GLIBC_2.34`) | Ubuntu `24.04` ARM64 (`49482926090`, Swift `6.0.3` `49306942106`, `.NET 10.0.405` `49298769732`, combined Rust-free `49614867645`, Python `3.10–3.14` `49590983810`), `manylinux_2_34_aarch64` via `qemu-aarch64` (`37/37`) | **Verified (all 7 SDKs).** `musl`/Alpine Linux is out of scope for `v0.1.0`. |
| **Windows `x64` MSVC** | Windows `x64` + Microsoft VC++ v14 Redistributable (`VCRUNTIME140.dll`) | Windows Server `2025` (`49482933049`, combined Rust-free `49614867645`, Python `3.10–3.14` `49590983810`) | **Verified (all 6 applicable SDKs).** Consumer Windows `10`/`11` `x64` and Server `2022` are inferred from MSVC ABI compatibility, not directly runtime-tested. |
| **Windows ARM64 MSVC** | Windows `11` ARM64 + VC++ v14 Redistributable; CPython `>=3.11` | Windows `11` ARM64 (`49482939565`, combined Rust-free `49614867645`, Python `3.11–3.14` `49590983810`, PE32+ `0xAA64` verified) | **Verified (all 6 applicable SDKs).** Official python.org never shipped a CPython `3.10` Windows ARM64 installer (`>=3.11` floor). |
| **macOS ARM64 & `x86_64`** | `macOS >= 13.0` (`LC_BUILD_VERSION minos = 13.0.0`, single-arch Mach-O) | `macOS 15` (`macos-15` ARM64 `49505385199`, `macos-15-intel` `x86_64` `49482946134`, combined Rust-free `49614867645`, Python `3.10–3.14` `49590983810`, `macosx_13_0_<arch>` verified) | **Verified (all 7 SDKs + 5-slice XCFrameworks).** `macOS 13`/`14` runtime execution is binary-targeted (`minos 13.0`), not directly runtime-tested on macOS 13/14 hosts. |
| **Android (JVM AAR & Flutter)** | Android API `24+` (`arm64-v8a`, `x86_64`, 53/53 16 KiB ELF aligned, `RTLD_NODELETE` + `DF_1_NODELETE`) | Android API `24` emulator (`5/5` PASS incl. un-flagged custom provider) & API `36` emulator (`4/4` PASS); Flutter ARM64 release APK built & verified | **Emulator-verified only for `v0.1.0`.** Physical Android ARM64 hardware execution is **deferred to `v0.1.x`** per maintainer policy approval. |
| **iOS (SwiftPM XCFramework & Flutter)** | `iOS >= 16.0` (`LC_BUILD_VERSION minos = 16.0`, `arm64` device + `arm64`/`x86_64` simulator slices) | SwiftPM Release consumers on `arm64` & `x86_64` iOS Simulators (`49505385199`, `49482952447`); Flutter `3.47.9` `arm64` iOS Simulator (`49482966072`) | **Simulator-verified only for `v0.1.0`.** Signed Release execution on a physical iPhone is **deferred to `v0.1.x`** (and `iOS 16` runtime is binary-targeted `minos 16.0`, not directly tested on iOS 16 hardware). |
| **Browser WASM (JS/TS & Dart Web)** | Chrome/Edge `>=116`, Firefox `>=124` (`128 ESR`), Safari / iOS Safari `>=17.4` (`AbortSignal.any`; COOP/COEP optional & compatible) | Live public HTTPS Cloudflare staging against real OFF & proxied USDA: Chromium `159`, Firefox `162`, macOS Safari `27.2` (`50238477453`), and **physical iPhone 15 Pro Safari** (Origin A `PASS/PASS`, Origin B `FAIL/FAIL`, `COOP`/`COEP`/`CSP`/`CORS`, `429` rate limiting) | **Verified live across all 4 browser families.** Minimum browser versions (`Chrome 116`, `Firefox 124`, `Safari 17.4`) are API-inferred from `AbortSignal.any`, not runtime-tested on those older browser releases. |

### Known `v0.1.0` limitations

- **Physical mobile native execution deferred to `v0.1.x`:** Android (`API 24` & `API 36`) and iOS (`arm64` & `x86_64` SwiftPM + Flutter `arm64`) native SDK binaries were validated on emulators/simulators, not yet on physical Android ARM64 or signed physical iPhone native builds (physical iPhone 15 Pro **Safari** WASM was verified live). Physical hardware runbooks are ready in [docs/m12-physical-device-runbook.md](docs/m12-physical-device-runbook.md).
- **Declared floors vs tested hosts:** Older OS and browser floors (`macOS 13/14`, `iOS 16`, consumer Windows `10/11` `x64`, Chrome `116`, Firefox `124`, Safari `17.4`) are enforced via binary deployment targets (`minos`, `<= GLIBC_2.34`) and static Web API audits (`AbortSignal.any`) rather than executed on legacy hosts unavailable on standard hosted runners.
- **Platform prerequisites:** Linux binaries require `glibc >= 2.34` (GNU; no `musl`/Alpine builds in `v0.1.0`). Windows native binaries dynamically import `VCRUNTIME140.dll` (Microsoft Visual C++ v14 Redistributable). Windows ARM64 Python wheels support CPython `3.11+` (`3.10` had no official python.org ARM64 installer).
- **Direct browser USDA proxy requirement:** Browser apps must route USDA requests through a consumer-operated HTTPS proxy that injects `X-Api-Key` server-side and restricts `Origin`; never ship USDA API keys in client bundles (see [docs/m12-public-https-staging.md](docs/m12-public-https-staging.md)).

For full details, see [M13.2 Publication Plan](docs/m13-2-publication-plan.md),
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
