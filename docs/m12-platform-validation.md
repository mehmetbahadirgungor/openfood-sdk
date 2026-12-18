# M12 external platform validation plan (M12.1 Public Beta & M12.2 Full Release)

Under the maintainer-approved staged public release strategy (**M12.1 Public Beta Readiness → M13.1 `0.1.0-beta.1` → M12.2 Full Release Readiness → M13.2 `0.1.0`**) and the **2026-12-18 maintainer `v0.1.0` release-policy approval**:
- All **39/39** multi-architecture release slices (`108/108` staged files), **12 combined 6-ABI packages (`72/72` embedded binaries)** with **6/6 truly Rust-free consumer verification** (`49614867645`), **41/41 multi-CPython wheels** (`49590983810`), and **4-browser live public HTTPS staging** (Chromium `159`, Firefox `162`, macOS Safari `27.2` `50238477453`, physical iPhone 15 Pro Safari) are **VERIFIED & DURABLY PRESERVED** (`25` sealed stages, `644` checksummed files) on candidate **`b75a98ca416cdd6f2a08734ccca20b966de5b7c2`** (source-equivalent to pre-rewrite `889102a62f838f32af3b6c6c3d2f483ca69e2be6` across all 9 production paths).
- **Physical Android ARM64 hardware and physical iOS native Release execution are explicitly deferred to `v0.1.x`** per maintainer approval (never claimed physically verified in `v0.1.0`; emulator/simulator evidence only).
- **Minimum-runtime Policy Items #2–#6 are APPROVED** per maintainer decision, with all user-facing documentation explicitly distinguishing empirically tested environments from declared/binary-enforced compatibility floors. See [M13.2 Publication Plan](m13-2-publication-plan.md).

The accepted production candidate on public `main` is **`b75a98ca416cdd6f2a08734ccca20b966de5b7c2`**
(cryptographically source-equivalent across all 9 production paths to immutable pre-rewrite evidence
candidate `889102a62f838f32af3b6c6c3d2f483ca69e2be6`, which superseded `77a7600cec7d1f25d44202164699ccc48d418bbe`
after remediating the Android API 24 `RTLD_NODELETE` / `DF_1_NODELETE` unloading defect). Prior `77a7600`
evidence is never relabeled as `889102a` or `b75a98ca`.
[Candidate 889102a impact and revalidation matrix](#candidate-889102a-impact-and-revalidation-matrix-historical-pre-rewrite-traceability)

## 🧭 Mandatory platform and runtime matrix (Reconciled for `v0.1.0`)

NFR-019 covers Linux, Windows, macOS, Android, iOS and Web across all seven SDKs.
Per the 2026-12-18 maintainer policy approval, every row below explicitly
separates **declared/binary compatibility floors** from **empirically tested
environments** and records the `v0.1.x` deferral of physical Android ARM64 and
physical iOS native Release execution.
[MVP scope](mvp-scope.md) · [NFR-019](non-functional-requirements.md) ·
[PoC platform table](binding-packaging-poc.md#-platform-coverage) ·
[M12.1 / M12.2 checklists](implementation-roadmap.md#release-readiness-checklists-m121-public-beta--m122-full-010)

| Target | Declared / Binary Floor (Policy #1–#7 Approved) | Empirically Tested Environment (`b75a98c` / equivalent `889102a`) | Reconciled M12.2 Status |
| --- | --- | --- | --- |
| Linux `x86_64` GNU | `glibc >= 2.34` GNU; Rust `1.91+`, Dart `>=3.10`, CPython `>=3.10`, Node `>=22`, Swift `6.0+`, JDK `17+`, `.NET 10.0`. `musl`/Alpine out of scope. | Local `b75a98c` (`m12-linux-x86_64-b75a98c`, all 7 SDKs), Ubuntu `24.04` combined Rust-free (`49614867645`), Python `3.10–3.14` (`49590983810`), digest-pinned `manylinux_2_34_x86_64` Docker (`37/37`). | **VERIFIED & SEALED (all 7 SDKs).** |
| Linux ARM64 GNU | `glibc >= 2.34` GNU; same offered SDK floors (`Swift 6.0+` retained). `musl`/Alpine out of scope. | Ubuntu `24.04` ARM64 (`49482926090`, `.NET 10.0.405` `49298769732`, GPG-verified Swift `6.0.3` `49306942106`, combined Rust-free `49614867645`, Python `3.10–3.14` `49590983810`), `manylinux_2_34_aarch64` via `qemu-aarch64` (`37/37`). | **VERIFIED & SEALED (all 7 SDKs).** |
| Windows `x64` MSVC | Windows `x64` + Microsoft VC++ v14 Redistributable (`VCRUNTIME140.dll`); CPython `>=3.10`, `.NET 10.0`, JDK `17+`, Node `>=22`, Dart `>=3.10`. | Windows Server `2025` (`49482933049`, combined Rust-free `49614867645`, Python `3.10–3.14` `49590983810`). Consumer Windows `10`/`11` `x64` and Server `2022` are ABI-inferred, not directly runtime-tested. | **VERIFIED & SEALED (all 6 applicable SDKs).** |
| Windows ARM64 MSVC | Windows `11` ARM64 + VC++ v14 Redistributable; CPython `>=3.11` (no official python.org 3.10 ARM64 installer). | Windows `11` ARM64 (`49482939565`, combined Rust-free `49614867645`, Python `3.11–3.14` `49590983810`, PE32+ `0xAA64` verified). | **VERIFIED & SEALED (all 6 applicable SDKs).** |
| macOS ARM64 | `macOS >= 13.0` (`LC_BUILD_VERSION minos = 13.0.0`, single-arch `arm64`, `macosx_13_0_arm64` wheels). | `macos-15` ARM64 (`49505385199`, `49581489443`, combined Rust-free `49614867645`, Python `3.10–3.14` `49590983810`). `macOS 13`/`14` runtime is binary-targeted (`minos 13.0`), not directly runtime-tested. | **VERIFIED & SEALED (all 7 SDKs + 5-slice XCFrameworks).** |
| macOS `x86_64` (Intel) | `macOS >= 13.0` (`LC_BUILD_VERSION minos = 13.0.0`, single-arch `x86_64`, `macosx_13_0_x86_64` wheels). | `macos-15-intel` (`49482946134`, `49581500480`, combined Rust-free `49614867645`, Python `3.10–3.14` `49590983810`). `macOS 13`/`14` runtime is binary-targeted (`minos 13.0`), not directly runtime-tested. | **VERIFIED & SEALED (all 7 SDKs + 5-slice XCFrameworks).** |
| Android (`arm64-v8a` & `x86_64`) | Android API `24+`, 16 KiB ELF aligned (`53/53`), `RTLD_NODELETE` + `DF_1_NODELETE`. | Android API `24` emulator (`5/5` PASS incl. un-flagged custom provider) & API `36` emulator (`4/4` PASS); Flutter ARM64 release APK built & verified (`m12-android-889102a`); 3/3 Flutter widget tests PASS. | **EMULATOR-VERIFIED FOR `v0.1.0`.** Physical Android ARM64 hardware execution deferred to `v0.1.x` per 2026-12-18 maintainer approval. |
| iOS (`arm64` device & `arm64`/`x86_64` simulators) | `iOS >= 16.0` (`LC_BUILD_VERSION minos = 16.0`); Flutter example `>=3.47.0` / Dart `>=3.13.0`. | SwiftPM Release consumers on `arm64` (`49505385199`) & `x86_64` (`49482952447`) iOS Simulators (all 4 configs); Flutter `3.47.9` `arm64` iOS Simulator (`49482966072`). `iOS 16` runtime is binary-targeted (`minos 16.0`). | **SIMULATOR-VERIFIED FOR `v0.1.0`.** Physical iPhone signed native Release execution deferred to `v0.1.x` per 2026-12-18 maintainer approval. |
| Browser WASM (JS/TS & Dart Web) | Chrome/Edge `>=116`, Firefox `>=124` (`128 ESR`), Safari / iOS Safari `>=17.4` (`AbortSignal.any`; COOP/COEP optional & compatible). | Live public HTTPS Cloudflare Free staging (real OFF & proxied USDA): Chromium `159`, Firefox `162`, genuine macOS Safari `27.2` (`50238477453`), and **physical iPhone 15 Pro Safari** (Origin A `PASS/PASS`, Origin B `FAIL/FAIL`, `429` rate limit). Legacy floor browser releases are API-inferred, not directly runtime-tested. | **VERIFIED LIVE ACROSS ALL 4 BROWSER FAMILIES.** |

Keep minimum consumer versions separate from pinned build tools. The Rust
builder is 1.96 and MSRV is 1.91. Xcode 26.6 provides Swift 6.3 and is not a
test of the Swift 6.0 manifest floor. Android uses Java 17 tooling even where
its AAR targets API 24. Existing Flutter staging contains an application
toolchain floor distinct from the Dart SDK floor.
[Cargo manifest](../Cargo.toml) · [Dart manifest](../packages/dart/openfood/pubspec.yaml) ·
[Flutter manifest](../examples/flutter/pubspec.yaml) · [Python manifest](../packages/python/openfood/pyproject.toml) ·
[npm manifest](../packages/javascript/openfood/package.json) · [Swift manifest](../packages/swift/openfood/Package.swift) ·
[JVM packager](../scripts/package/jvm.sh) · [.NET manifest](../packages/dotnet/OpenFood/OpenFood.csproj) ·
[iPhone 15 Pro launch OS](https://www.apple.com/newsroom/2023/09/apple-unveils-iphone-15-pro-and-iphone-15-pro-max/)

## 🔎 Existing evidence and gaps

| M12 requirement | Existing evidence or entry points | Remaining evidence |
| --- | --- | --- |
| Installed SDKs, custom callbacks, independent providers and ABI | Accepted Linux archives and clean consumer suites. production-sdks.yml runs JVM bridge tests and its non-Linux Python job uses raw provider libraries. Prepared native runner exercises actual packages and records process architecture. | Native host outputs for every selected row. Retest from final combined packages, including absent provider packages in single-provider configurations. Record minimum OS/ABI and runtime results separately. |
| Cross-language semantics | scripts/test/compatibility.sh, tests/compatibility/expected.json and the ephemeral HTTPS fixture. JavaScript and Dart browser fixtures cover deterministic provider behavior. | Capture shared fixture results on external hosts plus installed smoke tests. A source-linked compatibility run cannot establish full installed fixture parity. Exercise mobile language API/ABI and fixture checks in addition to the Pantry app. |
| Safety and quality | Accepted Linux production coverage including real Rust Wasm, Rust 1.91, Clippy, dependency checks, FFI, Miri, fuzzing and Gitleaks. production-rust.yml contains manual native/MSRV/security/Miri jobs. | Apply relevant non-Linux native and MSRV checks. Refresh dependencies and review redacted logs, privacy, security and current license terms near release. Avoid duplicating the accepted comprehensive Linux pass. |
| Device builds and execution | scripts/package/jvm.sh --android, scripts/test/jvm-android.sh and scripts/test/flutter-android-release.sh. New Android stage separates package assembly from ADB. Apple scripts use the prebuilt Flutter SDK and Swift XCFramework. | Execute both physical device requirements and the floor, ABI and page-size checks. Source-built, translated emulator and SDK simulator evidence do not satisfy physical execution. |
| Browser deployment | scripts/test/javascript-browser.sh and scripts/test/dart-packages.sh --web, accepted Linux coverage and prepared real Safari fixture. A static live check now consumes both packaged Web SDKs. | Safari results, final browser versions, installed Flutter Web in Safari if applicable, staging OFF/USDA CORS on both Web SDKs and denial from a second origin. |
| Benchmarks | The accepted Linux workloads in scripts/test/release-core-benchmark.sh and scripts/test/release-benchmarks.sh. Prepared host paths capture available platform baselines. | Each supported platform needs comparable release timings, p50/p95/p99, throughput, RSS/CPU, package size, cache scenarios, FFI overhead and controlled HTTPS input. Account for missing mobile, Safari and binding counters explicitly. Only repeated comparable runs support a performance regression decision. |
| Artifact integrity and provenance | The Linux release verifier checked 33 staged files and all six Cargo archives. Notices and representative private paths passed. The new evidence helper records immutable revisions and exact payload inventory. | Final multi-platform archives, cross-location checksum verification, inspection of tags/RIDs and license bytes, and post-assembly installed consumers. Practical signing procedure and final independent review and maintainer readiness approval remain open. |

[Current release evidence](release-validation.md) · [Approved quality and distribution gates](testing-ci-cd-design.md)

## 📦 Assembly and evidence

The native bootstrap checks the runner tools before building. A bare Ubuntu
24.04 preflight needs the C toolchain, `jq`, GNU `time`, OpenSSL, and the
standard Git, archive, and checksum utilities alongside the pinned language
tools. The bootstrap installs the Python, TypeScript, Wasm, Kotlin, and Maven
tools and checks them before package validation. The shared Apple desktop
bootstrap supplies `jq` for the same benchmark. Android staging checks the
pinned SDK/NDK tools before building, and browser staging checks Dart, Node,
npm, and Python. These paths can run without ripgrep.

M12 installs the checksum-pinned .NET 10.0.405 SDK into a dedicated directory
and invokes that executable by absolute path. The bootstrap, NuGet packaging,
temporary consumers, .NET compatibility fixture and benchmark check the
selected SDK. An install into the runner's shared directory can select a
newer SDK even when 10.0.405 is present. On Windows, runner Git keeps LF
checkout bytes and allows long paths. The native bootstrap links and runs
a Rust executable to confirm the MSVC toolchain before package builds.

The first Windows x64 run spent 6m 11s building wasm-bindgen during startup
and reached the C# bridge compile at the 40-minute cap. Windows x64 now
uses the SHA-256-pinned upstream 0.2.130 executable. Windows ARM64 still
builds the native tool from its locked dependencies. Native JVM packaging
builds the UniFFI generator once per checkout, and compatibility and
benchmarks use that executable. The compatibility libraries retain their
separate test-CA builds and benchmark libraries retain the release profile.
[Upstream wasm-bindgen release](https://github.com/wasm-bindgen/wasm-bindgen/releases/tag/0.2.130)

Both Windows workflows use a 90-minute job limit. The native consumer
and benchmark step stops by minute 78 of the Windows budget, leaving time
for a separately bounded package check, provenance step, and upload.
Linux ARM64 retains its 35-minute job limit. During a run, each native
phase reports start, completion, elapsed time, and exit status. The
verified archive includes `phase-timings.tsv`. Provenance and upload timing
are recorded in GitHub's step log because the payload is sealed first.
Failed jobs can retain an explicitly labeled diagnostics archive with only
allowlisted log tails and checksums. It contains no packages or release
provenance. GitHub job logs cover cancellations where the runner can no
longer upload.

### Linux ARM64 follow-up

- **Targeted exact `.NET SDK 10.0.405` batch (`scripts/test/m12-linux-arm64-dotnet.sh`) — PASSED:** Executed in [run 49298769732](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/49298769732) (`2m 45s`, 3 rounded min = USD 0.015 included compute) on `ubuntu-24.04-arm` (`Linux aarch64`) against candidate `889102a62f838f32af3b6c6c3d2f483ca69e2be6` @ `6534a6623049ea6301314da3e73d2c6637afb1db`. Verified `10/10` sealed files, 3 `EM_AARCH64` / `<= GLIBC_2.34` NuGet packages, 4 Rust-free consumers, 6/6 native ABI library tests, and `compatibility.sh dotnet`.
- **Targeted Swift `6.0.3` Linux ARM64 batch (`scripts/test/m12-linux-arm64-swift.sh`) — PASSED:** Executed in [run 49306942106](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/49306942106) (`8m 33s`, 9 rounded min = **USD 0.045** included compute) on `ubuntu-24.04-arm` (`Linux aarch64`) against candidate `889102a62f838f32af3b6c6c3d2f483ca69e2be6` @ `289067f11acd9b24726cd852b7edd9013d068d6c`. Authenticated official Swift `6.0.3` Ubuntu 24.04 `aarch64` against Swift.org's pinned 6.x GPG Release Signing Key (`52BB7E3DE28A71BE22EC05FFEF80A866B47A981F`, `VALIDSIG`), and verified `10/10` sealed files, 3 `EM_AARCH64` / `<= GLIBC_2.34` SwiftPM `.tar.gz` archives (`swift-tools-version: 6.0`, `.pc`, licenses/notices), 4 Rust-free SwiftPM consumers + 6/6 native ARM64 ABI library tests, and `compatibility.sh swift`. Simultaneously closes Swift Linux ARM64 and the Linux Swift 6.0 minimum floor.
- **`glibc 2.34` wheel floor (`scripts/test/m12-manylinux-floor.sh`):** Verifies the exact retrieved candidate `77a7600` Python wheels against digest-pinned PyPA `manylinux_2_34_x86_64` (`sha256:022042a7...`) and `manylinux_2_34_aarch64` (`sha256:e23618cb...`) root filesystems (`glibc 2.34`, CPython `3.10.22`), installing `core`, `off`, `usda`, and `both` with `--no-index` and executing the Pantry example, all provider fixtures, and all 37 Python unit tests including `test_installed_wheel_shutdown` and `test_diagnostics`. Local `x86_64` runs natively in Docker; local `aarch64` runs under `qemu-aarch64` user-mode emulation against the exact `aarch64` rootfs (and can optionally be confirmed natively on an ARM64 Docker host).

### Bounded Intel macOS continuation batch (Option B)

- **`scripts/test/m12-apple-runner.sh desktop-continuation --stage-only` + `scripts/test/m12-apple-finalize.sh`:** Wired to `.github/workflows/binding-poc-native.yml` via the registered main-branch choice `suite=rust-ios` on `macos-15-intel` (post-reset `timeout-minutes: 60`: validation step `48m`, independent `seal` step `4m`, independent `upload` step `5m`, diagnostics `3m`; max 61 rounded min with cleanup = **USD 3.782** included compute, expected ~35–37m / ~USD 2.23–2.29). Preserves all four Intel macOS gates that remained after attempt 3 (`run 49143686385`): all 7-SDK release-profile `compatibility.sh` (including Swift `@rpath/libOpenFoodBridge.dylib` + `otool -D`/`lipo`), all 7-SDK `release-benchmarks.sh`, 30-artifact `--native-desktop` integrity + 15 native `x86_64` Mach-O `lipo -archs` + read-only Python wheel `LC_BUILD_VERSION`/`LC_LOAD_DYLIB` reporting, and sealed `M12-PROVENANCE.json` (`target: apple-desktop-continuation-x86_64`). Reuses `$CARGO_TARGET_DIR/debug/openfood-bindgen` built by `jvm-packaging` (eliminating the ~3m 07s un-remapped rebuild observed in `run 49314527530`), skips unnecessary ephemeral `$tools` deletion on success, and decouples provenance sealing and upload so a completed validation cannot be lost during cleanup.

1. Build from a clean checkout of the approved validation SHA with the accepted
   baseline in Git history. Keep intermediates, credentials and device signing
   identities outside the evidence stage. Record actual runtime, architecture,
   toolchain versions, test commands and test scope.
2. Verify the copied final archives in fresh consumers with Rust absent from
   PATH for non-Rust SDKs. Stage the exact consumed archive or APK, test
   transcript, provenance and any benchmark CSV. Seal and verify the stage.

~~~sh
candidate=889102a62f838f32af3b6c6c3d2f483ca69e2be6
revision=$(git rev-parse HEAD)
python3 scripts/test/m12-evidence.py record --candidate "$candidate" --revision "$revision" --stage "$stage" \
  --channel android --target android-arm64-x64 --toolchain 'NDK 28.2.13676358'
python3 scripts/test/m12-evidence.py verify --candidate "$candidate" --revision "$revision" --stage "$stage" \
  --channel android --target android-arm64-x64
~~~

3. Check manifests again after retrieval. Retain both SHAs, a trusted runner
   run ID or local build/device record, and a separately stored digest of the
   evidence manifest. Private GitHub attestations require Enterprise Cloud.
   These manifests record integrity and build provenance without a service.
   Use an existing maintainer signing identity to sign both manifests offline
   if independent cryptographic authentication is required.
   [Private artifact attestations](https://docs.github.com/en/actions/how-tos/secure-your-work/use-artifact-attestations/use-artifact-attestations)
4. Assemble from one validation revision and version. Preserve each checked
   CPython wheel tag, six Cargo archives, the SwiftPM universal XCFramework
   and both Android AAR ABIs/POMs. Inspect Apple slices with lipo/vtool.
   Merge the existing per-platform native inputs as follows.

| Packager | Verified binary input layout |
| --- | --- |
| Dart Pub | OPENFOOD_DART_NATIVES_DIR has one subdirectory per Pub package containing the children of lib/src/native. Retain the validated --web assets. |
| npm | OPENFOOD_JS_NATIVES_DIR has one subdirectory per package containing the children of package/native. Retain Web exports and Wasm. |
| Maven JVM | OPENFOOD_JVM_NATIVES_DIR has one subdirectory per package containing the original JNA resource directories from the JAR. Keep POM, sources and Javadoc. Android coordinates remain separate. |
| NuGet | OPENFOOD_DOTNET_NATIVES_DIR uses package-ID directories with each validated RID/native tree. Keep RID validation and portable PDB checks enabled. |

Run the combined archive consumers on each intended platform and record the
new checksum manifest. The existing Linux verifier expects a Linux-only
layout with one wheel per SDK. Use its existing layout there and preserve
all multi-platform contributions in the separate evidence inventory.

## 📱 Physical devices

Android preparation uses the current SDK, Android build tools 36.0.0, NDK
28.2.13676358, Gradle 9.5, AGP 9.3.1 and Kotlin 2.2.21. Set the Java/Kotlin
and dependency tool variables documented by scripts/test/jvm-android.sh.
Run scripts/test/m12-android-stage.sh locally. It stages AARs and POMs, four
separate JVM consumer APKs and the production Flutter release-mode Pantry APK.
Use the same script with --verify to check APK signatures, 16 KiB ZIP and ELF
segment alignment, package metadata and bundled notice contents.
The fixtures use local development/debug signing. Keep the private key
local and use the same identity for reinstalling a staged fixture.
[ZIP alignment](https://developer.android.com/tools/zipalign) ·
[Android page sizes](https://developer.android.com/guide/practices/page-sizes)

No device was listed by ADB during preparation. Connect an authorized
physical ARM64 device over USB and run the end-to-end physical hardware
verification helper:

~~~sh
ANDROID_HOME=/path/to/Android/Sdk \
  bash scripts/test/m12-physical-android.sh "$stage" "$physical_evidence_dir"
~~~

The helper refuses emulated devices (`emulator-*`, `ro.kernel.qemu=1`,
`ranchu`/`goldfish`), requires `ro.product.cpu.abi=arm64-v8a`, verifies the
retained stage (`--verify`), records sanitized device model/OS/API/ABI/kernel
and `getconf PAGE_SIZE` with the serial redacted, runs all four staged JVM
consumer APKs (`core`, `off`, `usda`, `both`), installs and launches the staged
`openfood-pantry-android-arm64.apk`, records the Pantry interactive & offline
relaunch results, and seals `M12-PROVENANCE.json` + `M12-SHA256SUMS`.

Use `ANDROID_TEST_ABIS=x86_64` on native `x86_64` emulators (API 24 minimum
floor and API 36 current runtime) and record those separately.
[Pantry installation and interaction procedure](../examples/flutter/README.md)

For iOS, confirm access to a Mac with compatible Xcode, the USB-paired
iPhone 15 Pro with Developer Mode, a unique test bundle ID and a local
development signing identity/provisioning profile for that device. Use
existing provisioning or eligible Xcode Personal Team signing without
buying membership. Sign the prebuilt SDK Release app locally when
authorized. Verify Mach-O architecture, deployment target, installed signed
app digest and entitlements. Execute the same Pantry interactions and retain
signing and device identifiers privately. Record the separately executed
iOS 16 floor and simulator slices. [Apple validation and signing](m12-apple-validation.md)

## 🌐 Live browser staging

Build the static check from the verified same-version Dart and npm archives.
It installs npm packages offline and compiles a new Dart consumer from the
extracted archive manifests.

~~~sh
bash scripts/test/m12-browser-staging.sh "$dart_archives" "$npm_archives" "$site"
cp "$site/staging-settings.example.json" "$site/staging-settings.json"
~~~

Use an existing authorized or disposable HTTPS origin. Replace only the
public endpoint and fixture values. Require a consumer-operated USDA proxy.
Keep its key server-side, forward only bounded FDC reads with an exact origin
allowlist, and prevent key disclosure in URLs, logs, redirect targets,
responses, bundle contents or evidence. The SDK has no mandatory centralized
proxy. [USDA API key policy](https://fdc.nal.usda.gov/api-guide/)

For OFF, use the official staging environment with the published application
identification policy. A browser cannot reliably supply the required
User-Agent and the official staging endpoint can require Basic auth. If
necessary the maintainer-operated staging relay supplies authentication and
identification only upstream. Dart's browser wrapper does not set the
request User-Agent. Never paste staging authentication into the web page or
fall back to production. Keep the direct endpoint open if staging policy or
CORS prevents using it. [OFF staging and rate limits](https://openfoodfacts.github.io/documentation/docs/Product-Opener/api/)

Serve .wasm as application/wasm and modules as JavaScript. Use a restrictive
CSP with the emitted import-map hash, self scripts, wasm-unsafe-eval and
connect-src restricted to the authorized endpoints. Use COOP same-origin
and COEP require-corp for the Dart/Flutter isolation path. Allow only
necessary worker sources and require explicit CORS/CORP for off-origin
assets. Verify preflight and actual requests.

In Chromium, Firefox and Safari, record version and OS and click Run once.
Require lookup and search for both providers in both SDKs. The page sends
one lookup and one search per provider and SDK with a timeout and zero
retries. Allow at least one minute between browser runs. Stop on 401, 403,
429 or unexpected traffic. Repeat on a second controlled origin excluded
from the allowlist, and require browser refusal and absent permissive CORS.
Keep sanitized statuses, policy headers and result markers. Do not retain
a raw HAR. Record iOS Safari separately and repeat at the approved floors.

Local pre-deployment verification of the unmodified staging site, CSP hash,
COOP/COEP/CORP headers, `application/wasm` MIME type, exact-origin OFF/USDA
relays, secret non-disclosure, and second-origin CORS refusal is automated via
`python3 scripts/test/m12-browser-staging-local.py <dart-archives> <js-archives>`
(verified against Chromium and Firefox over ephemeral local HTTPS). Public
HTTPS live staging against real OFF staging and a Cloudflare Free USDA proxy
was subsequently executed and verified across Chromium `159`, Firefox `162`,
genuine macOS Safari `27.2` (`50238477453`), and physical iPhone 15 Pro Safari,
then torn down cleanly (see [Public HTTPS Staging](m12-public-https-staging.md)).

## 🔁 Candidate 889102a impact and revalidation matrix (Historical Pre-Rewrite Traceability)

*Historical traceability note:* The table below records the original `77a7600 -> 889102a` impact analysis prior to the public repository launch; all subsequent `b75a98ca` single-SHA rebuilds (`39/39` slices, `12` combined 6-ABI packages, `41/41` Python wheels, `macosx_13_0_<arch>` wheel tag alignment, and 4-browser live public HTTPS staging) are now **completed and sealed** as summarized in the top matrix above.

Production candidate `889102a62f838f32af3b6c6c3d2f483ca69e2be6` differs from prior candidate `77a7600cec7d1f25d44202164699ccc48d418bbe` **only** in:
- `bindings/provider-native/Cargo.toml`: adds `target_os = "android"` to the existing `libc = "0.2"` dependency (`Cargo.lock` is byte-identical; zero new crates).
- `bindings/provider-native/src/host.rs`: adds `open_library()` passing `RTLD_LAZY | RTLD_LOCAL | RTLD_NODELETE` strictly under `#[cfg(target_os = "android")]`; `#[cfg(not(target_os = "android"))]` executes the identical `Library::new(path)`.
- `scripts/package/jvm.sh` & `scripts/test/dart-android-build.sh`: appends `-C link-arg=-Wl,-z,nodelete` (`DF_1_NODELETE`) strictly for Android `--target *-linux-android` builds.
- Test/verification harnesses only: `bindings/provider-native/tests/libraries.rs`, `packages/jvm/tests/android/.../MainActivity.java`, `scripts/test/jvm-android.sh`, `scripts/test/m12-android-stage.sh`.

**Traceability rule:** Prior `77a7600` artifacts are **never** relabeled as belonging to `889102a`. Where non-Android machine code and runtime behavior are demonstrably invariant, prior `77a7600` evidence is retained strictly as engineering-equivalence evidence under its original SHA, while final combined release archives and any platform requiring strict single-candidate SHA provenance must be assembled/verified from `889102a`:

| Platform / artifact family | Direct code/binary impact from `77a7600` -> `889102a` | Prior `77a7600` evidence status | Required validation on candidate `889102a` |
| --- | --- | --- | --- |
| **Android AARs, JVM APKs & Flutter ARM64 APK** | **DIRECTLY CHANGED** (`RTLD_NODELETE` in `libopenfood_uniffi.so` & `libopenfood_dart_bridge.so`, `DF_1_NODELETE` on all 23 `libopenfood_*.so`). | **Superseded** (API 24 failed on `77a7600`). | **Completed locally on `889102a`:** fresh stage sealed (53 ELF 16 KiB + `DF_1_NODELETE`), API 24 **5/5 PASS** (including un-flagged custom provider proof), API 36 **4/4 PASS**, Flutter widget tests **3/3 PASS**. Physical ARM64 hardware execution still open. |
| **Rust crates (`crates/*`) & `Cargo.lock`** | **UNCHANGED** (`crates/*`, `Cargo.toml`, `Cargo.lock`, `rust-toolchain.toml`, licenses/notices byte-identical). | Equivalent; re-verified locally on `889102a`. | **Completed locally on `889102a`:** `scripts/test/rust.sh`, `rust-packages.sh`, MSRV `1.91.0`, `cargo audit`, `cargo deny`, `third-party-notices.py --check`, `release-core-benchmark.sh` all PASSED. |
| **Linux `x86_64` (7 SDKs + `glibc 2.34`)** | **None in compiled runtime code** (`#[cfg(not(target_os = "android"))]` identical; `Cargo.lock` identical). | Superseded by direct `889102a` rebuild (`glibc 2.34` native Docker 37/37 PASS also confirmed). | **Completed & sealed directly on `889102a`** (`target/m12-linux-x86_64-889102a/`, 56 sealed files, 33/33 release candidate artifacts across all 7 SDKs incl. `Swift 6.4.3`, `Dart 3.10.0 --web`, exact `.NET 10.0.405`, `CPython 3.10.22`, `Node v22.0.0`, `JVM 17`, `Cargo`; 18/18 `EM_X86_64` ELF `<= GLIBC_2.34`; 7-SDK compat & benchmarks PASS). |
| **Linux ARM64 (all 7 SDKs incl. `.NET 10.0.405` & Swift `6.0.3`)** | **None in compiled runtime code** (`#[cfg(not(target_os = "android"))]`). | Engineering-equivalent under `77a7600` (`run 48701195878` + `qemu-aarch64` `glibc 2.34` 37/37 PASS); never relabeled as `889102a`. | **Exact `.NET SDK 10.0.405` (`run 49298769732`, `2m 45s`, USD 0.015) AND Swift `6.0.3` (`run 49306942106`, `8m 33s`, USD 0.045) PASSED & sealed directly on `889102a`!** Rebuild remaining Linux ARM64 artifacts (`dart`, `javascript`, `python`, `jvm`) from `889102a` at final assembly if strict single-SHA archive policy is enforced (~USD 0.16 post-reset). |
| **Windows `x64` & Windows ARM64** | **None in compiled runtime code** (`#[cfg(not(target_os = "android"))]`, Windows uses `Library::new`). | Engineering-equivalent under `77a7600` (`run 48762596841` `win-x64`, `run 48867799941` `win-arm64`); never relabeled as `889102a`. | No functional re-test needed for the Android fix; rebuild Windows release binaries from `889102a` post-reset (~USD 1.40 total) if strict single-candidate SHA provenance is required for final combined packages (and because local `target/` copies of prior `77a7600` runs were cleaned externally on disk). |
| **macOS ARM64 & iOS ARM64 Simulators** | **None in compiled runtime code** (`#[cfg(not(target_os = "android"))]`, Apple uses `Library::new`). | Engineering-equivalent under `77a7600` (Codemagic M2 builds `6b1f0a6fdbc5e1154479e793` & `6b1fac0ebddbd5451f9e4d1b`); never relabeled as `889102a`. | **Codemagic `889102a` rebuilds prepared (not dispatched):** all 3 workflows (`m12-macos-arm64`, `m12-ios-simulator`, `m12-safari`) pinned to `889102a` with single sealed evidence + failure diagnostic archives (~45 M2 min actual / 240m cap vs ~450/500 free M2 min remaining, USD 0). Physical iPhone signed Release (`m12-physical-ios-verify.sh`) must build from `889102a`. |
| **macOS `x86_64` (Intel) & `x86_64` iOS Simulator** | **None in compiled runtime code**; compatibility/benchmarks/integrity verified in diagnostics, sealed upload still open. | Attempt 3 (`run 49143686385`) partial consumer evidence under `77a7600`; continuation attempt 1 (`run 49314527530`) on `889102a` passed all 10/10 phases (7-SDK compat incl. Swift, 7-SDK benchmarks, 30 archives / 15 Mach-O in diagnostics; `m12-evidence.py` 46/46 in Step 6 log) before timing out 1.5s later during cleanup (diagnostics only retrieved — not counted as sealed artifact upload). | Do NOT retry on remaining ~USD 0.710 allowance. Post-reset `suite=rust-ios` hardened (`60m` job / `48m` `--stage-only` validate / independent `4m` `m12-apple-finalize.sh` seal + `5m` upload, max USD 3.782 post-reset); `x86_64` iOS simulator (`m12-swift-ios.sh`) remains open on `889102a`. |
| **Browser WASM (Chromium, Firefox, Safari, iOS Safari)** | **None** (`openfood-provider-native` is `#![cfg(not(target_arch = "wasm32"))]`, completely excluded from `wasm32`). | 100% invariant under `77a7600` (Codemagic Safari 26.5 build `6b1fb76b5b127f6f8cbb204e` + local Chromium 159 / Firefox 162 HTTPS staging); never relabeled as `889102a`. | Fresh `889102a` Dart Web + JS WASM archives sealed in `target/m12-linux-x86_64-889102a/`; Codemagic `m12-safari` `889102a` rebuild prepared (~4m M2). Public HTTPS live staging (Chromium, Firefox, desktop Safari, physical iOS Safari) remains open. |

### 🐍 macOS Python provider wheel deployment-tag investigation (`macosx_15_0` vs `macosx_13_0`)

- **Observed discrepancy:** On Codemagic ARM64 (`macOS 26.5.1`), all three wheels were tagged `macosx_13_0_arm64`. On GitHub Actions `macos-15-intel` (`macOS 15.8.3`, `run 49314527530`), `openfood` was tagged `cp310-cp310-macosx_13_0_x86_64` while `openfood_off` and `openfood_usda` were tagged `py3-none-macosx_15_0_x86_64`.
- **Verified root cause:** `scripts/test/m12-apple.sh:13` exports `MACOSX_DEPLOYMENT_TARGET=13.0`, so Cargo compiles all three native libraries targeting `13.0`. `maturin 1.10.2` honors `MACOSX_DEPLOYMENT_TARGET=13.0` (and inspects Mach-O `minos`), producing `macosx_13_0_<arch>`. By contrast, `setuptools 80.9.0` (`packages/python/openfood-{off,usda}/setup.py` `ProviderWheel.get_tag()` -> `sysconfig.get_platform()` -> `_osx_support.get_platform_osx(_config_vars, ...)`) reads **CPython's compile-time `_config_vars['MACOSX_DEPLOYMENT_TARGET']`**, not a lower environment variable. Codemagic used `uv python install 3.10` (`python-build-standalone`, build target `11.0` -> `max(13.0, 11.0) = 13.0`), whereas GitHub `actions/setup-python@v5` installed CPython `3.10.22` built natively on macOS 15 (`_config_vars['MACOSX_DEPLOYMENT_TARGET'] = '15.0'` -> `15.0`).
- **Binary evidence gathered (ARM64) & missing evidence (Intel):** Direct Mach-O inspection of the retrieved Codemagic ARM64 wheel payloads confirmed `LC_BUILD_VERSION(platform=1, minos=13.0.0, sdk=26.5.0)` across all three wheels, with `libopenfood_off_native.dylib` and `libopenfood_usda_native.dylib` linking ONLY `/usr/lib/libiconv.2.dylib` and `/usr/lib/libSystem.B.dylib` (zero `libpython` linkage). Intel `.whl` binaries were not retrieved from `run 49314527530` (diagnostics only), and macOS 13/14 runtime execution has not been tested on either architecture.
- **Action taken (strictly no unverified retagging):** Neither `packages/python/*/setup.py` nor `scripts/package/python.sh` was modified (preserving candidate `889102a` invariance and prohibiting unverified retagging). Read-only Mach-O `LC_BUILD_VERSION` (`minos`/`sdk`) + `LC_LOAD_DYLIB` logging was added to `scripts/test/m12-apple.sh`'s `package-integrity` phase so the upcoming Codemagic `889102a` and post-reset Intel runs record exact binary deployment targets automatically for an evidence-backed maintainer decision (e.g., aligning Intel CI Python to `uv`/standalone CPython `3.10` if macOS 13 runtime evidence is gathered, or keeping `macosx_15_0_x86_64` under Policy #5A).

### 🧩 Multi-architecture assembly readiness, durable evidence archive & missing-artifact inventory

Verified release evidence is preserved outside `target/` in the git-ignored durable archive `m12-evidence-archive/` (`.gitignore`) using `scripts/package/m12-preserve-evidence.py` so `cargo clean` or `target/` disk cleanup cannot remove verified release artifacts:
- `m12-evidence-archive/sealed/`: immutable, read-only (`a-w`) copies of provenance-sealed stages (`M12-PROVENANCE.json` + verified `M12-SHA256SUMS` + `checksum_manifest_sha256`).
- `m12-evidence-archive/diagnostics/`: immutable, read-only (`a-w`) copies of bounded failure diagnostics (`M12-DIAGNOSTICS.json` + `M12-DIAGNOSTIC-SHA256SUMS`), strictly segregated from sealed release packages.
- `ARCHIVE-MANIFEST.json`, `ARCHIVE-SHA256SUMS`, `README.txt`, and `DO_NOT_DELETE_RELEASE_EVIDENCE` protect and index every preserved file (`python3 scripts/package/m12-preserve-evidence.py verify`).

`scripts/package/m12-assemble-inventory.py` (default roots: `m12-evidence-archive/sealed` and `target`; tested by `scripts/test/m12-assemble-inventory-test.py`) scans strictly provenance-sealed stages, rejects unsealed/legacy dirs and superseded `77a7600` Android stages, never relabels prior candidates as `889102a`, and stages the exact `OPENFOOD_{DART,JS,JVM,DOTNET}_NATIVES_DIR` merge trees plus `cargo/`, `python/`, `swift/`, and `android/` collections with an `ASSEMBLY-PROVENANCE.json` manifest.

Current durable inventory across all **39 required multi-architecture release slices** (`python3 scripts/package/m12-assemble-inventory.py inventory --roots m12-evidence-archive/sealed`):
- **39/39 `SEALED_CANDIDATE` (`0` `EQUIVALENT_PRIOR`, `0` `MISSING`)**, preserved read-only across **`25` sealed stages**, `1` segregated diagnostic bundle, and **`644` checksummed archive files** (`python3 scripts/package/m12-preserve-evidence.py verify`: PASS, `0` leaks):
  - All 6 desktop native stages (`linux-x64`, `linux-arm64`, `win-x64`, `win-arm64`, `osx-x64`, `osx-arm64`), 5-slice Apple XCFrameworks, `arm64` & `x86_64` SwiftPM + Flutter iOS Simulators, Android AARs + Flutter ARM64 APK (`m12-android-889102a`), and single-arch `macosx_13_0_<arch>` Python wheels.
  - Final combined 6-ABI multi-architecture packages (`m12-combined-multiarch-49614867645`, `72/72` embedded binaries, verified across `6/6` truly Rust-free desktop runners in `49614867645`).
  - Complete `41/41` multi-CPython wheel matrix (`m12-python-matrix-*-49590983810`).
  - Complete 4-browser live public HTTPS staging evidence (`m12-public-https-staging-chromium-firefox`, `m12-public-https-staging-macos-safari-50238477453`, `m12-public-https-staging-ios-safari-iphone15pro`).

## 📋 Approved minimum-runtime and platform-support policy decisions (Maintainer Sign-Off 2026-12-18)

All seven policy areas below are **CLOSED / APPROVED** for `v0.1.0` under the maintainer's 2026-12-18 release-policy approval. Every user-facing document (`README.md`, `CHANGELOG.md`, `docs/release-validation.md`, and issue `#1`) explicitly separates **empirically tested environments** from **declared or binary-enforced compatibility floors**, and defers physical Android ARM64 and physical iOS native Release execution to `v0.1.x`:

| # | Policy area | Empirical evidence on `b75a98c` (`889102a`) | Approved `v0.1.0` policy | Status |
| --- | --- | --- | --- | --- |
| 1 | Swift on Linux ARM64 | `run 49306942106`: GPG-verified Swift `6.0.3` (`aarch64-unknown-linux-gnu`), 4 Rust-free SwiftPM consumers, 6/6 native ABI tests, `compatibility.sh swift`, `EM_AARCH64` / `<= GLIBC_2.34`. | **1A — Retained:** Broad Swift Linux ARM64 and Swift `6.0` floor support verified directly. | **CLOSED** |
| 2 | CPython 3.10 on Windows ARM64 & multi-CPython ABI | `run 49590983810`: **41/41 wheels** (`cp310`–`cp314` across Linux `x64`/`arm64`, Windows `x64`, macOS `x64`/`arm64`; `cp311`–`cp314` on Windows `ARM64` + `12` `py3-none` provider wheels). No official python.org 3.10 `win_arm64` installer exists. | **2A — Approved:** Keep `requires-python = ">=3.10"`, publish all 41 verified wheels (`cp310–cp314`), and explicitly document `win_arm64` as CPython `>=3.11`. | **APPROVED** |
| 3 | Linux `glibc` / OS floor | `24/24` combined Linux ELFs & `14/14` Python Linux wheels verified `<= GLIBC_2.34`; digest-pinned `manylinux_2_34` `x86_64` (Docker) & `aarch64` (`qemu-aarch64`) passed `37/37`. | **3A — Approved:** Declare Linux desktop floor as `glibc >= 2.34` GNU (`Ubuntu 22.04+`, `Debian 12+`, `RHEL 9+`); document `musl`/Alpine as unsupported in `v0.1.0`. | **APPROVED** |
| 4 | Windows OS floor & MSVC runtime | `24/24` combined Windows PE32+ binaries (`0x8664`/`0xAA64`) & `13/13` Python wheels import `VCRUNTIME140.dll`. Empirically tested on **Windows Server 2025 (`x64`)** and **Windows 11 (`ARM64`)** (`49482933049`, `49482939565`, `49614867645`). | **4A — Approved:** Distinguish empirically tested Windows hosts from ABI-inferred Windows `10`/`11` `x64` / Server `2022` compatibility, and document the Microsoft VC++ v14 Redistributable prerequisite. | **APPROVED** |
| 5 | macOS 13 / iOS 16 / Swift 6.0 & Flutter floor | `LC_BUILD_VERSION` verified `minos 13.0` (all macOS binaries + `macosx_13_0_<arch>` Python wheels `49581489443`/`49581500480`) and `minos 16.0` (iOS XCFrameworks & `arm64`/`x86_64` iOS Simulators `49505385199`/`49482952447`/`49482966072`). Empirically tested on `macOS 15` (`x86_64` & `arm64`) and iOS Simulators. | **5A — Approved:** Preserve `minos 13.0`/`16.0` targets and Swift `6.0` floor, explicitly distinguish empirically tested `macOS 15` & iOS Simulators from binary-targeted `macOS 13/14` & `iOS 16`, document Dart `>=3.10.0` vs Flutter example `>=3.47.0`, and defer physical iPhone native Release execution to `v0.1.x`. | **APPROVED** |
| 6 | Numerical Browser WASM floor & COOP/COEP | Static Web API audit confirms `AbortSignal.any` (`packages/javascript/openfood/src/client.ts:450`) sets floor `Chrome/Edge >=116`, `Firefox >=124` (`128 ESR`), `Safari / iOS Safari >=17.4`. Empirically tested live via Cloudflare Free HTTPS staging on Chromium `159`, Firefox `162`, macOS Safari `27.2` (`50238477453`), and physical iPhone 15 Pro Safari. | **6A — Approved:** Declare API-inferred numerical browser floors explicitly separated from tested modern browser versions, and document COOP/COEP as optional/compatible. | **APPROVED** |
| 7 | Linux ARM64 `.NET SDK 10.0.405` parity | `run 49298769732` + `run 49482926090` + combined Rust-free `run 49614867645`: exact `.NET 10.0.405` verified natively on `ubuntu-24.04-arm`. | **7A — Completed:** Parity closed directly on candidate `b75a98c` (`889102a`). | **CLOSED** |

## 🆓 Post-public M12.2 free standard GitHub-hosted runner execution (COMPLETED at USD 0)

After M13.1 launched public repository `mehmetbahadirgungor/openfood-sdk` (`id=1497366709`), every remaining M12.2 matrix batch executed at **USD 0.00** on free standard public GitHub-hosted runners and was durably preserved read-only under `m12-evidence-archive/sealed/`:

| Completed M12.2 Batch | Public Standard Runner | Completed Run ID(s) | Outcome |
| --- | --- | --- | --- |
| Apple ARM64 desktop + 5-slice XCFramework + ARM64 iOS Simulator + Safari | `macos-15` | `49505385199`, `49482966072`, `49482972846`, `49581489443`, `50238477453` | **PASS & SEALED** |
| Native Intel `x86_64` macOS + `x86_64` iOS Simulator | `macos-15-intel` | `49482946134`, `49482952447`, `49581500480` | **PASS & SEALED** |
| Linux ARM64 remaining ecosystems | `ubuntu-24.04-arm` | `49482926090` (+ `49298769732` `.NET`, `49306942106` `Swift 6.0.3`) | **PASS & SEALED** |
| Windows `x64` & Windows ARM64 single-SHA rebuilds | `windows-2025`, `windows-11-arm` | `49482933049`, `49482939565` | **PASS & SEALED** |
| Combined 6-ABI assembly + 6/6 Rust-free verification | All 6 desktop runners | `49614867645` (`13/13` PASS) | **PASS & SEALED** |
| 41/41 Multi-CPython ABI wheel matrix (`cp310–cp314`) | All 6 desktop runners | `49590983810` (`6/6` PASS) | **PASS & SEALED** |

Per the 2026-12-18 maintainer `v0.1.0` policy approval, physical Android ARM64 (`m12-physical-android.sh`) and physical iPhone signed native Release (`m12-physical-ios-verify.sh`) are explicitly deferred to `v0.1.x` (while physical iPhone 15 Pro **Safari** live public HTTPS staging passed and is sealed).

## 💰 Historical zero-spend planning record (Pre-M13.1 private-repository era)

*Historical note:* The cost tables, local preparation bullets, and step ordering below preserve the pre-M13.1 private-repository planning record from December 9–14, 2026 before the public repository launch and M12.2 completion documented above. Pricing and image availability checked December 9, 2026 while the repository was private:
Official rates are USD 0.005/min for Linux ARM64, USD 0.010/min for either
Windows architecture and USD 0.062/min for macOS Intel. GitHub rounds
each job up to a whole minute. The included USD value is shared with other
eligible compute. The user-supplied approximately USD 13.89 is provisional.
The read-only account usage endpoint returned HTTP 404 and reported that
the current credential lacks the required user scope. Verify the remaining
included compute and Actions artifact storage in the owner's billing view
and verify the USD 0 paid Actions budget and hard usage block before each
dispatch. Preserve headroom for other workloads. [Official runner labels](https://docs.github.com/en/actions/reference/runners/github-hosted-runners) ·
[Runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing) ·
[Included usage](https://docs.github.com/en/billing/reference/product-usage-included) ·
[Budget controls](https://docs.github.com/en/billing/how-tos/set-up-budgets) ·
[Account usage API permissions](https://docs.github.com/en/rest/billing/usage#get-billing-usage-summary-for-a-user)

| Provider and manual batch | Runner and target | Planning estimate | First attempt cap | Cap with one retry |
| --- | --- | ---: | ---: | ---: |
| GitHub suite dart | ubuntu-24.04-arm | 22–32 min / USD 0.110–0.160 included | 35 min / USD 0.175 | 70 min / USD 0.350 |
| GitHub suite windows-jvm | windows-2025, Windows x64 | 46–65 min / USD 0.460–0.650 included | 90 min / USD 0.900 | 180 min / USD 1.800 |
| GitHub suite windows-arm | windows-11-arm | 52–75 min / USD 0.520–0.750 included | 90 min / USD 0.900 | 180 min / USD 1.800 |
| GitHub suite swift | macos-15-intel (desktop 7 SDKs; `swift-ios` decoupled) | 55–72 min / USD 3.410–4.464 included | 90 min / USD 5.580 (USD 5.642 w/ cleanup) | 180 min / USD 11.160 |
| GitHub suite flutter-ios | ubuntu-24.04-arm (targeted Swift `6.0.3` Linux ARM64; previously `.NET 10.0.405` passed in `run 49298769732`) | 8–15 min / USD 0.040–0.075 included | 25 min / USD 0.125 (USD 0.130 w/ cleanup) | 50 min / USD 0.260 |
| GitHub suite rust-ios | macos-15-intel (post-reset Option B continuation: 7-SDK compat/bench/integrity + decoupled seal/upload) | 34–38 min / USD 2.108–2.356 included | 60 min / USD 3.720 (USD 3.782 w/ cleanup) | 120 min / USD 7.564 |
| GitHub total (original four single-target jobs) | Four single-target jobs | 175–244 min / USD 4.500–6.024 included | 305 min / USD 7.555 | 610 min / USD 15.110 |
| Codemagic m12-macos-arm64 | Personal mac_mini_m2 | 45–75 min | 100 min | 200 min |
| Codemagic m12-ios-simulator | Personal mac_mini_m2 | 40–65 min | 95 min | 190 min |
| Codemagic m12-safari | Personal mac_mini_m2 | 15–30 min | 45 min | 90 min |
| Codemagic total | Three jobs, one at a time | 100–170 min | 240 min | 480 min |
| Local | Android builds/device, staged browser; reusable Linux evidence | Four Android consumer builds plus one Flutter release build | Zero hosted minutes | Zero hosted minutes |

The estimates are scheduling ranges, not measured hosted run times. The caps
come from the workflow timeouts. Reserve the listed worst case before each
job. With the raised 90-minute Windows and Intel macOS caps, the full
four-batch GitHub ceiling with one capped retry each is USD 15.110 (USD 7.555
for one attempt each); reconfirm remaining included compute against the
specific batch cap before every dispatch. The Windows allowance through
cleanup is 91 rounded minutes or USD 0.910 for one execution, and 182 minutes
or USD 1.820 with a separately authorized retry; the Intel macOS allowance
through cleanup is 91 rounded minutes or USD 5.642 for one execution. Keep
GitHub artifact retention at one day and allow enough private storage for the
exact packages selected. It is a separate quota shared with GitHub Packages.
A failed or cancelled run still uses accrued compute.
Reprice any change in runner, timeout, supplemental OS-floor runs or extra
attempts before approving execution. Unknown OS-floor and device access
cannot be assigned a confirmed hosted cost. Prefer existing equipment,
compatible local VMs and already included standard runners where they can
provide the actual required runtime. [GitHub usage and storage](https://docs.github.com/en/billing/concepts/product-billing/github-actions)

Codemagic's Personal plan has 500 free M2 minutes monthly, one parallel
build and a 120-minute maximum per build. The 480-minute ceiling leaves
20 minutes from the stated full allowance. Only use the personal M2 runner
with paid billing disabled. The standard overage rate is USD 0.095/min
with billing enabled. Team, M4, Windows, Linux, App Preview, testing
services and external distribution integrations are outside this plan.
Confirm Xcode 26.6 is offered on M2 and the expected simulator and Safari
are usable. The image supplies macOS 26.5.1 and Xcode 26.6 with iOS 26.5
SDK. Verify the native process runtime even if the tool installer succeeds.
[Codemagic free plan and rates](https://docs.codemagic.io/billing/pricing/) ·
[Personal plan limits](https://codemagic.io/pricing/) ·
[Xcode 26.6 runner](https://docs.codemagic.io/specs-macos/xcode-26-6/) ·
[Apple Xcode support](https://developer.apple.com/xcode/system-requirements/) ·
[Native Windows ARM64 JDK downloads](https://learn.microsoft.com/en-us/java/openjdk/download)

The hosted builders pin .NET SDK 10.0.405, published December 8, 2026. The
direct Windows ARM64 and Mac SDK downloads use the published SHA-512 checksums.
The Linux preparation fixtures passed with the existing .NET 10.0.404 SDK.
The language floor remains .NET 10. [Microsoft .NET 10 releases](https://dotnet.microsoft.com/en-us/download/dotnet/10.0)

## 🧪 Local preparation evidence

- The portable local runner checks passed with the exact staged Dart, npm,
  Python, JVM and NuGet archives. Dart including native AOT and npm each
  passed four consumer configurations. CPython 3.10 passed 36 tests and
  five provider ABI cases. JVM and NuGet also passed their installed
  consumer and ABI checks. The six native compatibility selections and
  the non-Apple portable benchmark passed on Linux x86_64.
- The Android stage produced three AARs and their metadata, four independently
  restored JVM consumer APKs and the Flutter ARM64 Pantry release-mode APK.
  All five APK signatures and ZIP alignment checks passed. The artifact
  verifier checked 53 packaged ELF libraries for 16 KiB alignment. The
  four staged JVM APKs ran successfully on a native x86_64 Android API 36
  emulator with 4 KiB runtime pages. Android API 24 minimum-floor validation
  subsequently **passed 5/5** on remediated candidate `889102a` (alongside
  API 36 **4/4**); physical Android ARM64 hardware execution was subsequently
  deferred to `v0.1.x` per 2026-12-18 maintainer approval.
- The browser staging assembler installed the three verified npm archives
  offline and compiled the Dart consumer from the three extracted Pub
  archives. Two settings tests passed, including credential URL and
  provider production endpoint rejection. Desktop Safari offline browser
  validation passed, local HTTPS staging passed on Chromium 159 and Firefox
  162, and live public HTTPS Cloudflare staging subsequently passed across
  Chromium `159`, Firefox `162`, macOS Safari `27.2` (`50238477453`), and
  physical iPhone 15 Pro Safari.
- Provenance regressions passed altered and missing file, unexpected file,
  symlink, expected revision, checksum and cross-platform ordering checks.
  Local Bash, GitHub workflow and Codemagic configuration checks passed.

## ▶️ Historical execution order (Pre-M13.1 Private Planning Record; Superseded by Completed M12.2 Above)

*The numbered sequence below preserves the pre-M13.1 private-branch planning order; for the reconciled M12.2 completion status and next-step M13.2 publication procedure, see the top matrix above and [M13.2 Publication Plan](m13-2-publication-plan.md).*

1. Verify the clean validation revision against the accepted baseline.
   Authorize its push to implementation/mvp separately. Confirm platform
   floors, a matching macOS 13/iOS 16/minimum browser runtime, Android ARM64
   device availability, a compatible signing Mac and the staging origins.
2. Assemble Android and browser candidates locally, verify exact staged
   files, and execute supported locally available floor checks. Use the
   already accepted Linux evidence for the remaining comparable scopes.
3. Recheck product-specific usage and hard stops. Reuse the passing standard
   Linux ARM64 and Windows x64 evidence. Complete their targeted runtime
   checks separately, then run the Windows ARM64 and native Intel batches
   after authorization. GitHub requires a workflow path on the default
   branch for workflow_dispatch. The already-registered binding-poc-native.yml
   path exists on main. Its implementation-branch version reuses the named
   suite inputs above and accepts only implementation/mvp. Confirm the selected
   revision and branch before approval. Dispatching the default main version
   would run a different suite. Never choose all. If GitHub rejects the
   ref-specific workflow, defer execution pending an authorized registration
   arrangement. This preparation does not modify main. [Manual dispatch rules](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/manually-run-a-workflow)
4. On Personal M2, run macOS desktop, iOS simulator and Safari as separate
   manual batches. Diagnose failures and reserve at most one capped retry
   per batch. Confirm Safari Remote Automation capability before using a
   large retry window. Use a supervised existing Mac if it is unavailable.
5. Verify downloaded hashes, finish exact minimum-runtime and mobile
   consumer gates, execute both signed physical targets and run the Live
   staging checklist. Record scope for each failure instead of substituting
   a translated run, simulator, new OS, source build or bridge compile.
6. Assemble the final private multi-platform packages and rerun clean
   consumers, finalize benchmarks, inspect evidence for credentials and
   path leaks, obtain independent final review and explicit approval.
   M12 and any M13 activity remain separate.
