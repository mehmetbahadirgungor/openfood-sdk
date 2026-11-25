# Binding & Packaging Proof of Concept

🚧 **Phase open.** The first follow-up builds exercised the binding technologies directly. POC-007 and POC-008 remain open until the distribution and browser gaps below are resolved. The approved architecture and seven MVP ecosystems remain in scope. All code in this phase lives under `experiments/`.

## 🔎 Scope and baseline

The audit covers the approved documents under `docs/`, commit `e1b15d4` and the subsequent history through `2dfa268`. The former Python ctypes, Java JNI and C++ Node-API experiments remain useful ABI baselines. Their results are excluded from the PyO3, UniFFI and NAPI-RS acceptance cells. The later Dart lifecycle change uses instance registries. The headless FRB test already exercises removal while a callback is pending, and the separate replacement case is covered by the new binding fixtures where shown below.

The approved requirements name Linux, Windows, macOS, Android, iOS and Web. [Testing & Distribution](testing-distribution.md) explicitly defers the exact per-ecosystem platform matrix and toolchain versions. The architecture coverage table records concrete candidates for follow-up. It makes no release-support commitments about unapproved combinations.

## 🧪 Acceptance matrix

The checks apply to the specific runtime in the column heading. **BLOCKED** means the fixture or platform evidence is still missing. **FAIL** means an attempted configuration failed. **NOT APPLICABLE** applies only to OS-thread safety in the single-threaded direct browser fixture and to Rust-free consumption of the Rust source API.

| Check | Rust Linux x64 | Dart FRB Linux x64 | Python Linux x64 | Swift macOS ARM64/x64 | Kotlin Linux x64 | Java Linux x64 | Node/TS Linux x64 | C# Linux x64 | Flutter Web Chromium | JS/TS Web Chromium |
|---|---|---|---|---|---|---|---|---|---|---|
| Host calls Rust | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS |
| Rust calls host provider | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS |
| Bidirectional async | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS |
| Separate provider packages share core | PASS¹ | PASS² | PASS | BLOCKED | BLOCKED | BLOCKED | PASS | BLOCKED | BLOCKED | PASS |
| Multiple isolated instances | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS |
| Dynamic registration and removal | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS |
| In-flight removal and lifetime | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS |
| Cancel and timeout propagate to provider | PASS | PASS | PASS | BLOCKED | PASS | BLOCKED | PASS | PASS | PASS | PASS³ |
| Typed errors cross boundary | PASS | PASS | PASS | PASS | PASS | BLOCKED | PASS | PASS | PASS | PASS |
| Cleanup and callback lifetime | PASS | BLOCKED | PASS | PASS | BLOCKED | BLOCKED | BLOCKED | PASS⁴ | BLOCKED | BLOCKED |
| Concurrent operations | PASS⁵ | BLOCKED | PASS | PASS | PASS | PASS | PASS | PASS | BLOCKED | PASS |
| Concurrent OS threads | PASS | BLOCKED | BLOCKED | BLOCKED | BLOCKED | BLOCKED | BLOCKED | PASS | BLOCKED | NOT APPLICABLE |
| Prebuilt consumer installs and runs without Rust | NOT APPLICABLE | BLOCKED | PASS | PASS | PASS | PASS | PASS | PASS | PASS⁶ | PASS⁶ |
| Host-idiomatic public API shape | PASS | BLOCKED | PASS | BLOCKED | PASS | BLOCKED | PASS | BLOCKED | BLOCKED | BLOCKED |

1. The Rust loader uses two independently compiled local native libraries in one Rust registry. Cargo provider-package distribution and automatic artifact discovery remain open.
2. Two local pub packages register with the same FRB instance. The native Dart script separately uses Dart FFI to forward to provider libraries. The direct Rust loader proves those same binaries can be called without a host-language round trip.
3. The direct browser consumer passes `AbortSignal` through Rust and asserts callback rejection for explicit abort and browser timeout. Cancellation is cooperative.
4. The C# implementation holds callbacks through in-flight native calls and releases the managed handle through a Rust-owned release callback. The harness exercises removal, disposal and replacement. A stress test for disposal racing many asynchronous provider operations is still missing.
5. The native loader runs eight parallel calls on OS threads. The native async trait fixture independently exercises pending operations and cancellation on Tokio.
6. Chromium executes served, prebuilt output. This checks delivery to the browser. Separate npm provider tarballs passed in the direct browser fixture. Equivalent FRB provider packaging and a packaged public API remain open.

## 📦 POC-007 and POC-008

| ID | Result | Evidence |
|---|---|---|
| POC-001–003 | ✅ PASS on tested FRB targets | Native Dart VM and Chromium executed calls and awaited callbacks in both directions. |
| POC-004A | ✅ PASS on Linux x64 | Local Dart packages share an instance. Independent wheels and npm tarballs also passed on Linux x64. |
| POC-004B | ✅ PASS on Linux x64 | Direct Rust libloading registry loaded two versioned C ABI provider binaries, called them directly and retained the selected provider after removal. |
| POC-005 | ✅ PASS on tested FRB targets | Linux Dart VM and Chromium excluded the removed provider from new calls while the pending callback completed. |
| POC-006 | ✅ PASS on native Linux and Chromium | Dart caught a provider exception and returned a generated typed outcome with a stable error enum. Rust returned that outcome to Dart. The historical raw callback exception panic still makes host exception capture necessary. |
| POC-007 | 🚧 BLOCKED overall | Clean Linux core/provider wheel, npm and NuGet install/run probes passed. FRB loaded existing artifacts without Rust on runtime PATH. SwiftPM and NuGet native installs also passed on the applicable runners in the evidence table. Maven resolved the generated Kotlin JAR plus embedded native shared library and ran Kotlin and Java consumers with Rust absent from PATH. Ecosystem-format installs and platform coverage remain open below. |
| POC-008 | 🚧 BLOCKED overall, browser execution PASS | Chromium returned `PASS POC-001/002/003/004A/005/006: browser Flutter/WASM runtime` and fetched a 3,170,371-byte Rust WASM module. The direct wasm-bindgen TypeScript probe also executed in Chromium. The browser matrix lists the remaining acceptance gaps. |

## 🖥 Platform coverage

A platform PASS here refers to execution of the fixture named in the evidence section. The acceptance matrix above determines feature coverage.

| Ecosystem | Linux x64 | Linux ARM64 | Windows x64 | Windows ARM64 | macOS ARM64 | macOS x64 | Android ARM64/x64 | iOS device ARM64 / simulators | Web |
|---|---|---|---|---|---|---|---|---|---|
| Rust | PASS | PASS | PASS | BLOCKED | PASS | PASS | BLOCKED | BLOCKED | See browser WASM |
| Dart / Flutter | PASS | BLOCKED | BLOCKED | BLOCKED | BLOCKED | BLOCKED | PASS x64 and translated ARM64 / BLOCKED native ARM64 | BLOCKED | PASS Chromium |
| Python | PASS | BLOCKED | BLOCKED | BLOCKED | BLOCKED | BLOCKED | NOT APPLICABLE | NOT APPLICABLE | NOT APPLICABLE |
| Swift | NOT APPLICABLE | NOT APPLICABLE | NOT APPLICABLE | NOT APPLICABLE | PASS | PASS | NOT APPLICABLE | PASS ARM64 simulator / BLOCKED device and x64 simulator | NOT APPLICABLE |
| Kotlin / Java | PASS | BLOCKED | BLOCKED | BLOCKED | BLOCKED | BLOCKED | BLOCKED | NOT APPLICABLE | NOT APPLICABLE |
| JavaScript / TypeScript | PASS Node | BLOCKED | BLOCKED | BLOCKED | BLOCKED | BLOCKED | NOT APPLICABLE | NOT APPLICABLE | PASS Chromium |
| C# | PASS | PASS | PASS | BLOCKED | PASS | PASS | NOT APPLICABLE | NOT APPLICABLE | NOT APPLICABLE |

“NOT APPLICABLE” in the platform table records a combination outside the binding candidates exercised or planned in this phase. It is not an approved scope exclusion. Additional browsers, deployment CSP, cross-origin transport and target-minimum OS/ABI compatibility are open.

## 🔁 Reproduction and evidence

Run from the repository root on the stated host. The experiment Cargo lockfiles pin transitive Rust dependencies. Local Linux x64 tests used Rust/Cargo 1.96.0 on Arch Linux. The provider fixtures use stable synthetic responses and require no upstream credentials.

| Fixture | Versions and execution evidence | Rerun |
|---|---|---|
| Rust native async API | Tokio 1.48.0. `rust_provider_removal_and_cancellation … ok` after exercising typed missing-provider failure, task abortion, timeout, and final reference counts. | `cargo test --locked --manifest-path experiments/uniffi-binding/Cargo.toml --test rust_consumer` |
| Rust direct loading | libloading 0.8.9. `PASS direct native provider loading, isolation, replacement, typed error and concurrent calls`. The Dart native-package script uses the same source fixture. Direct loading passed on Ubuntu 24.04 x64/ARM64, Windows Server 2025 x64 and macOS 15 x64/ARM64 in the SwiftPM Actions run. | `bash experiments/native-binding/run.sh` |
| Dart | Flutter 3.50.0-0.3.pre, Dart 3.15.0-122.0.dev, FRB 2.13.0. The headless rerun printed PASS for POC-001/002/003/004A, POC-004B, POC-005, the POC-006 envelope and POC-007 runtime. The regenerated fixture also printed `PASS FRB typed provider error`. | Prepare the disposable app as in [Dart instructions](../experiments/dart-binding/README.md), then `bash experiments/dart-binding/run-headless.sh "$APP"`. |
| Flutter Android APK | ✅ PASS Android API 36 x86_64, Emulator 37.1.11, NDK 28.2.13676358, Gradle 9.5.0, AGP 9.3.1 and the Flutter/FRB versions above. The release APK installed and logcat printed `PASS POC-004A: separate Dart packages and retained callbacks`. The APK build compiled Rust via Cargokit. A one-worker, 1.5 GiB Gradle build followed by a disk-backed emulator succeeded after earlier simultaneous attempts were OOM-killed. | [Android release APK commands](../experiments/dart-binding/README.md#android-release-apk) |
| Flutter Android ARM64 ABI | ✅ PASS translated execution on Android API 36. The same release command with `--target-platform android-arm64` built an APK containing ARM64 Flutter and Rust libraries. `adb install --abi arm64-v8a` selected `primaryCpuAbi=arm64-v8a` and POC-004A passed on an x64 emulator using `libndk_translation.so`. Native ARM64-host execution remains BLOCKED pending an authorized ARM64 device or emulator. | `ANDROID_ABI=arm64-v8a bash experiments/dart-binding/run-android-apk.sh SERIAL /path/to/app-release.apk`. |
| Python | CPython 3.14.10, PyO3 0.27.2, pyo3-async-runtimes 0.27.0, Tokio 1.48.0, Maturin 1.10.2 and setuptools 80.9.0. Pip installed one `cp314-manylinux_2_34_x86_64` core wheel and two `py3-none-any` provider wheels. The consumer printed `PASS PyO3 wheel: asyncio callbacks, registry lifecycle, typed errors, cancellation and timeout`. | `TOKIO_WORKER_THREADS=2 bash experiments/python-binding/pyo3/run-linux.sh`. Run in a normal process environment. The restricted local sandbox stalled cross-thread event-loop wakeups. |
| Kotlin / Java | UniFFI 0.29.4, Kotlin 2.2.21, coroutines 1.8.0, JNA 5.17.0, OpenJDK 17.0.21.1. Output included `PASS Kotlin UniFFI async callbacks, typed errors, isolation, replacement and timeout cancellation` and `PASS Java caller and provider through UniFFI with isolation and in-flight replacement`. Java implements the callback with `Continuation` and completes it on a worker. | Set `JNA_JAR` and `COROUTINES_JAR` to absolute paths, put `kotlinc` on PATH and run `bash experiments/uniffi-binding/run-jvm-linux.sh`. |
| Maven UniFFI package | ✅ PASS Linux x64 with Maven 3.9.12 and the Kotlin/JDK versions above. Maven installed `org.openfood.poc:uniffi-linux-x64:0.1.0`, resolved its POM dependencies into a clean consumer directory, and Kotlin/Java loaded the embedded native library from the JAR. The Java test completed an in-flight callback after removal and replacement. | Set the same JNA and coroutines paths as above and run `bash experiments/uniffi-binding/run-maven-linux.sh`. |
| Swift strict generated code | ❌ FAIL on Apple Swift 6.1.2 / Xcode 16.4, ARM64 and x64. UniFFI 0.29.4 emits a `Task` closure that Swift 6 rejects with a sending/data-race diagnostic. | GitHub [initial macOS run](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/45548362716). The follow-up script compiles generated bindings in Swift 5 language mode and the consuming module in Swift 6 mode. |
| Swift compatibility module and SwiftPM | ✅ PASS on macOS 15 ARM64 and x64 with Apple Swift 6.1.2, Xcode 16.4 and Rust 1.96.0. A Swift 6 executable loaded bindings compiled in Swift 5 mode. A separate SwiftPM consumer restored the local prebuilt XCFramework and passed without Rust on PATH. ARM64 also packaged the iOS device and simulator slices. A subsequent Actions run booted an iPhone 16 ARM64 simulator, installed the consumer and printed the same PASS. [iOS simulator run](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/45557907948) | `bash experiments/uniffi-binding/run-swift-macos.sh` and `bash experiments/uniffi-binding/run-spm-macos.sh`. On macOS ARM64 set `BUILD_IOS_SLICES=1 RUN_IOS_SIM=1` to build the iOS slices and run the simulator probe. [Actions logs](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/45549671868) |
| Swift callback lifetime | ✅ PASS on macOS ARM64/x64 and iOS ARM64 simulator. Removal excluded the selected provider from new calls. A replacement served the new query, the old query completed through the retained callback, and a weak reference cleared after completion. | Existing Swift and SwiftPM commands above. [Actions logs](https://github.com/mehmetbahadirgungor/openfood-sdk/actions/runs/45559940645) |
| Node / TypeScript | Node 22.23.1, npm 10.9.8, Node-API 8, NAPI-RS 2.16.17, TypeScript 5.9.3. Strict `tsc --noEmit` passed, three tarballs installed offline, and the consumer printed `PASS NAPI-RS npm packages: callback promises, isolation, replacement, concurrency, cancellation and timeout`. | `TSC=/absolute/path/to/tsc bash experiments/node-binding/napi-rs/run-linux.sh`. |
| C# | .NET SDK 8.0.419 / net8.0. Passed locally and on Ubuntu 24.04 x64/ARM64, Windows Server 2025 x64 and macOS 15 x64/ARM64 in the SwiftPM Actions run. Local `OpenFood.Poc.Callback.0.1.0.nupkg` built and restored from a disposable feed. `PASS C# LibraryImport: SafeHandle, callback lifetime, isolation, replacement and typed errors`. | `bash experiments/csharp-binding/run.sh`. Use the matching host .NET SDK and Rust toolchain to create the package. The consumer runs with Rust tools removed from PATH. |
| C# async P/Invoke | ✅ PASS locally on Linux x64 with .NET SDK 8.0.419. The NuGet consumer verified that managed async providers return control while pending, then complete through Rust. Explicit cancellation, timer-based timeout and typed provider failure crossed the C ABI. The asynchronous probe takes a provider per operation. Registry integration and additional OS runs remain open. | `bash experiments/csharp-binding/run.sh` |
| FRB browser | Flutter/Dart and FRB versions above, nightly Rust 1.102.0 (739adecd4, 2026-11-24) with `rust-src`, wasm-pack 0.13.1, wasm-bindgen 0.2.92, Chromium 158.0.8127.36, Playwright Core 1.56.1. Chromium verified cross-origin isolation, `application/wasm` and the WASM header. Flutter used its release Web build with a JavaScript Dart frontend and Rust WASM. Both FRB hosts sent cooperative cancellation and timeout through a Rust-owned one-shot callback. The timeout timer runs on the host. | `bash experiments/wasm-binding/run.sh "$APP"`, then `node experiments/wasm-binding/chromium-test.cjs "$APP/build/web"` with Playwright Core on `NODE_PATH`. |
| Direct browser | Stable Rust 1.96.0, wasm-bindgen 0.2.120, wasm-bindgen-futures 0.4.70, js-sys 0.3.97; Chromium, Playwright and TypeScript versions above. The generated declaration file compiled, both instances executed and the browser fixture verified result/rejection propagation. npm installed separate core, OFF, and USDA tarballs offline and both providers registered into one instance at runtime. | `bash experiments/wasm-binding/wasm-bindgen/run.sh` with the same Playwright setup and `TSC` pointing to TypeScript 5.9.3. |

## 🚧 Remaining acceptance gates

- **Packaging and target runs.** The iOS device and x64 simulator runtime validation, Android emulator/AAR install, Maven provider packages and Dart prebuilt package installs, and equivalent native installs on untested candidate OS/CPU pairs still need executable harnesses and target runs. The repository has Actions enabled, and the native workflow exercises actual supported hosted runners. The macOS ARM64 runner built iOS ARM64 device and ARM64/x64 simulator slices into an XCFramework. The ARM64 simulator slice passed runtime testing. An authorized iOS device environment is required for device evidence.
- **Callback contracts.** Finish C# integration of the asynchronous operation with the dynamic provider registry, Swift cancellation and Java callback-release coverage, and host-thread and cleanup stress tests where the acceptance matrix leaves cells open.
- **Browser.** Independently packaged FRB provider assets, callback cleanup, and cross-origin/production deployment tests remain open. Confirm CSP, COOP/COEP and the approved transport constraints before selecting the Web distribution defaults.
- **Release support matrix.** Run further candidate platforms under their actual host runtime and record the exact runtime, architecture, minimum OS/ABI and package format. The approved documents defer final platform commitments.
