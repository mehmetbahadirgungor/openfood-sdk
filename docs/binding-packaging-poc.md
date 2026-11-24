# Binding & Packaging Proof of Concept

Status: **POC-001–006 pass on Linux x64; POC-007 is partial; POC-008 is blocked and unverified**, as of 2026-11-24. The approved MVP still includes all seven language ecosystems. These experiments do not implement the SDK or change the approved scope.

## Acceptance results

| ID | Result | Evidence and boundary |
|---|---|---|
| POC-001 | ✅ PASS — Linux x64 | Dart called Rust through generated Flutter Rust Bridge (FRB) bindings and received the expected result. |
| POC-002 | ✅ PASS — Linux x64 | Rust invoked a Dart-defined provider callback. |
| POC-003 | ✅ PASS — Linux x64 | Rust awaited an asynchronous Dart callback and returned its result. |
| POC-004A | ✅ PASS — Linux x64 | Separate local Dart provider packages registered into an instance-owned registry. Repeated, empty and UTF-8 queries; duplicate IDs; removal; and two independent registries using the same provider ID were exercised. |
| POC-004B | ✅ PASS — Linux x64 | Two separately compiled Rust `cdylib`s were loaded through Dart FFI and called through a versioned C ABI using caller-owned byte buffers. No Rust trait object, `String`, `Vec`, allocator or panic crossed the library boundary. This validates the ABI shape, not a finished cross-platform provider loader or published package. |
| POC-005 | ✅ PASS — Linux x64 | Removing a provider prevents new operations from selecting it; a callback already copied into an in-flight operation remains alive and completes. Each registry is isolated, and its mutex is not held across `await`. Cancellation was not tested or implied by removal. |
| POC-006 | ✅ PASS with an error-envelope requirement | A Dart callback catches its own exception and returns an explicit `error:` envelope. Rust maps it to an error result and FRB returns an error to Dart. A directly thrown Dart callback exception caused a Rust-side panic in the first attempt; raw foreign exceptions must not escape the callback boundary. The string envelope is test scaffolding; production should use a typed error protocol. |
| POC-007 | 🟡 PARTIAL | Prebuilt native artifacts ran with `cargo` and `rustc` removed from the runtime `PATH` in the Dart, Java and Node consumer checks. Node packages were locally packed and installed; a Java JAR and JNI library were assembled. The Flutter Linux release build itself invoked Cargo through Cargokit, so building from source still required Rust. Registry publication, prebuilt core distribution, Python wheels, Swift/Kotlin/C# packages, and non-Linux artifact matrices were not tested. |
| POC-008 | ⛔ BLOCKED — unverified | No browser WebAssembly artifact was built or executed. `wasm32-unknown-unknown` was not installed; `wasm-pack` was absent; codegen could not install it because crates.io DNS lookup failed. Flutter also could not fetch the exact web SDK for the installed engine because `storage.googleapis.com` DNS lookup failed. Chromium was present, but no WASM artifact was available to test. The browser-only acceptance entrypoint passed `flutter analyze --no-pub` against the generated bindings, which does not establish WASM compilation or browser runtime support. |

The tests exercised the native Linux x64 path only. They do not establish macOS, Windows, iOS, Android, browser, or other CPU architecture support.

The earlier interactive Linux run also printed `PASS POC-004B: separate native Rust providers via Dart FFI`. Dart forwarded callbacks to the two libraries using explicit paths. That run exercised the successful ABI version check, repeated searches and removal from a shared registry. Direct Rust plugin loading and automatic native asset discovery remain unverified.

## Environment and reruns

| Tool | Version / state |
|---|---|
| OS / architecture | Linux x86_64 |
| Rust / Cargo | 1.96.0 |
| Flutter / Dart | 3.50.0-0.3.pre / 3.15.0-122.0.dev |
| FRB codegen | 2.13.0 |
| Python | 3.14.10 |
| Node.js / npm | 22.23.1 / 10.9.8 |
| Java | JDK 21 (Java JNI consumer); JDK 17 is also installed |
| Missing toolchains | `swiftc`, `kotlinc`, Gradle, .NET SDK and `tsc` were not installed |
| Rust WebAssembly target | Only `x86_64-unknown-linux-gnu` was installed |

The temporary Flutter project is `/tmp/openfood-poc.7a0mWxnG/openfood_binding_poc`. The Flutter Linux release build succeeded. Since the desktop app could not open a display, the FRB runtime checks ran in a headless Dart VM process against the generated native library. The exact commands for the platform baselines are in the READMEs under `experiments/`.

The Linux rerun sequence was:

```bash
bash experiments/dart-binding/run-packages.sh /path/to/openfood_binding_poc
bash experiments/dart-binding/run-native-packages.sh /path/to/openfood_binding_poc
bash experiments/python-binding/run.sh /path/to/libpoc_native_off.so /path/to/libpoc_native_usda.so
bash experiments/jvm-binding/run.sh /path/to/libpoc_native_off.so /path/to/libpoc_native_usda.so
bash experiments/node-binding/run.sh /path/to/libpoc_native_off.so /path/to/libpoc_native_usda.so
```

All commands above exited successfully in this environment. The Dart run printed PASS for POC-001/002/003/004A, POC-004B, POC-005, POC-006, and the prebuilt-runtime portion of POC-007. The Python, Java JNI, and Node-API baselines printed PASS. These language baselines intentionally distinguish a C ABI smoke test from validation of each approved binding technology.

## Ecosystem findings

| Ecosystem | Verified here | Unverified scope | Recommendation |
|---|---|---|---|
| Dart / Flutter | FRB native Linux binding, async Rust-to-Dart callback, separate Dart packages, per-instance registration and lifecycle, C ABI provider libraries, and error-envelope propagation. | Mobile targets, web, other native operating systems and published package installation. | Keep FRB as the Flutter binding candidate. Keep the callback registry owned by each SDK instance. Ship prebuilt native artifacts or a tested build-from-source path so Flutter consumers do not need Rust. |
| Python | `ctypes` loaded the two independent C ABI libraries; UTF-8, empty input, an oversized-input error and Python `asyncio` wrapper/custom coroutine behavior passed. | This is not PyO3. The wrapper called synchronous native functions inside a coroutine; no Rust future or Python callback crossed into Rust. No wheel was built. PyO3 and its async integration were unavailable in the local Cargo cache and could not be fetched. | Use the approved PyO3 candidate for an idiomatic Python SDK. Evaluate `pyo3-async-runtimes` or the pinned PyO3 async support against `asyncio`; test Rust futures, Python async providers, exceptions, cancellation, interpreter shutdown and wheels before selection. |
| Swift | Not compiled or run. `swiftc` and Xcode were unavailable. | UniFFI-generated Swift API, callbacks, async behavior, SPM package and Apple native targets. | Prefer UniFFI as the binding candidate. Validate callback ownership, error enums, cancellation and Swift 6 `Sendable` constraints. Distribute matching XCFrameworks and generated Swift sources via Swift Package Manager, then test macOS and iOS. |
| Kotlin / Java | A Linux JDK 21 consumer called independent native C ABI provider libraries through a hand-written JNI C++ shim. The Java `CompletableFuture` wrapper, UTF-8 including a supplementary Unicode character, empty input and error mapping passed. A local JAR was built and run without Cargo or Rust on runtime `PATH`. | No Kotlin compiler, Gradle, Android SDK configuration or UniFFI generator was available. The Java future wrapper did not validate an async Rust-to-Java callback; the custom Java future case was an API-shape check. No Maven publication or Android ABI was tested. | Prefer UniFFI-generated Kotlin bindings for the Kotlin/Android API, with a Java-friendly facade if Java ergonomics are required. Validate async provider callbacks on the JVM and Android, callback lifetime, cancellation and Maven/AAR packaging. Treat the JNI baseline as evidence that a C ABI can be called from Java, not as a final binding choice. |
| JavaScript / TypeScript | A Node-API v8 C++ addon loaded the C ABI provider libraries. Three independent local npm tarballs (core, OFF and USDA) were packed, installed offline into a consumer, and run without Cargo or Rust on runtime `PATH`. Promise behavior, custom JS callback return, errors, UTF-8 and empty input passed. | The addon was not NAPI-RS, its custom callback was returned as a JavaScript Promise rather than invoked by Rust, TypeScript declarations were not compiled (`tsc` absent), and only Linux `.so` packages were produced. Browser compatibility is separately blocked under POC-008. | Use NAPI-RS for Node.js. Test Promise/future mapping and use `ThreadsafeFunction` or the current NAPI-RS callback mechanism for Rust-to-JS provider callbacks, with correct JS-thread dispatch and cleanup. Use a separate wasm-bindgen/FRB web build for browsers; a Node addon is not a browser artifact. |
| C# | Not compiled or run; no .NET SDK or C# compiler was installed. | P/Invoke, callback lifetime, NuGet/RID packaging and runtime behavior. | Use the stable C ABI with .NET `LibraryImport` (or `DllImport` where appropriate), `SafeHandle` for native resources, and rooted callbacks for as long as Rust may call them. Validate Linux, Windows and macOS NuGet runtime assets. |

The Python, JNI and Node experiments are under `experiments/python-binding/`, `experiments/jvm-binding/` and `experiments/node-binding/`. The JNI and Node harnesses compile their C++ shims locally; neither is a production implementation. The browser blocker and validation steps are in `experiments/wasm-binding/README.md`.

## Architectural findings

### Binding and provider boundaries

- Keep the shared business logic in the Rust core. Give each language a native-facing wrapper that maps the common data model and errors to idiomatic APIs.
- Do not pass Rust trait objects, `String`, `Vec`, `Box`, panic payloads or Rust allocator-owned buffers between independently compiled libraries. Use an explicit C ABI version, fixed-width/status types, byte pointer plus length, caller-owned output buffers and documented ownership. The PoC C ABI is intentionally small; production needs a public header, error codes, capacity negotiation, compatibility policy and platform ABI tests.
- A provider's upstream implementation can ship separately. A language package can expose a wrapper that calls its own provider artifact and registers a callback with the SDK instance. The Dart POC did this for both Dart packages and separately built native Rust libraries. It did not establish a universal package manager, loader or registry protocol for every target language.
- Keep provider version compatibility independent of Rust implementation details. Version the provider contract and native ABI separately from package versions; reject incompatible ABI versions before calling into a library.

### Async callbacks, lifecycle and errors

- Store provider callbacks on the SDK instance, not in a global singleton. The Dart harness passed two registry instances with the same provider ID and verified isolation.
- Clone callback handles before invoking them and never hold a synchronous lock across `await`. Removal excludes future operation snapshots; an in-flight operation keeps its callback alive until completion.
- Treat removal and cancellation as separate operations. If cancellation is required, add an explicit token/handle and define cooperative cancellation, timeout, shutdown and in-flight drain semantics for each language.
- Route callbacks onto their owning runtime or event loop. Rust worker threads must not directly enter Python, JavaScript, Swift, Kotlin or C# managed runtimes without the binding's supported dispatch mechanism.
- Catch exceptions at the foreign callback boundary and return a typed error representation. The POC confirmed that a directly thrown Dart callback exception can panic the Rust worker. A string-prefixed envelope was sufficient for the smoke test but should become a structured error enum carrying stable code, message and retryability metadata.

### Native and browser distribution

- A runtime process can load already-built native artifacts without Rust. That was demonstrated for Dart, Java and Node. This does not yet prove a complete registry release, supported-target matrix or consumer installation flow.
- Cargokit built the Flutter Linux core from Rust source and logged that precompiled binaries were disabled. Therefore, the current Flutter packaging path does not prove a no-Rust source-build experience. A release plan must either attach verified prebuilt binaries for each target triple or explicitly validate consumer-side Rust builds and their prerequisites.
- Package native artifacts per ecosystem and platform: for example pub plugin/platform libraries, Python wheels, npm optional/platform packages, Maven classifiers/AARs, XCFrameworks, and NuGet RID assets. Keep provider packages separately installable. None of the Apple, Android or Windows package matrices was built here.
- Browser WebAssembly is a separate target from Node native addons. Confirm the core and all dependencies compile for `wasm32-unknown-unknown`; use browser-compatible networking and JavaScript `Promise`/Rust `Future` interop; test real browser fetch, exceptions and callback behavior. Native sockets, OS APIs, dynamic libraries and thread assumptions must not be assumed to exist in a browser.

## Recommended binding technologies

These remain recommendations until the unverified platform tests pass:

1. **Rust:** native Rust API.
2. **Dart / Flutter:** Flutter Rust Bridge; add a verified prebuilt artifact strategy and typed error/cancellation contract.
3. **Python:** PyO3 with explicit async integration to Python `asyncio`; verify the selected, pinned PyO3 API because async support is evolving.
4. **Swift:** UniFFI, with Swift 6 concurrency checks and XCFramework/SPM validation.
5. **Kotlin / Java:** UniFFI-generated Kotlin as the primary API, with a Java-facing facade if needed. Keep JNI as a fallback for unsupported shapes.
6. **JavaScript / TypeScript on Node:** NAPI-RS and separately packaged native provider artifacts. Compile declarations with TypeScript and test Node ABI/platform matrices.
7. **JavaScript / TypeScript in browsers:** wasm-bindgen/FRB WebAssembly output, independently built and tested from Node packages.
8. **C#:** stable C ABI through `LibraryImport`/P/Invoke; use `SafeHandle` and explicit callback roots.

This recommendation combines each ecosystem's async and callback mechanism with a stable native boundary; it does not expand or reduce the approved MVP. Review the official technology notes linked below before pinning versions: [PyO3 async/await](https://pyo3.rs/main/ecosystem/async-await.html), [UniFFI async support](https://mozilla.github.io/uniffi-rs/latest/futures.html), [UniFFI Swift bindings](https://mozilla.github.io/uniffi-rs/latest/swift/overview.html), [NAPI-RS](https://napi.rs/docs/more/examples), [wasm-bindgen futures](https://rustwasm.github.io/docs/wasm-bindgen/print.html), and [.NET native interop best practices](https://learn.microsoft.com/en-us/dotnet/standard/native-interop/best-practices).

## Unresolved blockers and reproducible validation procedures

### Browser WebAssembly — POC-008

Blocker: the Rust WebAssembly target and `wasm-pack` were unavailable. `rustup target add wasm32-unknown-unknown` failed because `static.rust-lang.org` was not resolvable. FRB `build-web` attempted to install `wasm-pack` and failed resolving `index.crates.io`. Flutter Web requested engine SDK `ce82991aa89ac0542146e634aa48533cd8a89f67`; `storage.googleapis.com` could not be resolved. No build or browser execution was marked as passed.

After a network-enabled Linux environment has the matching Flutter SDK and Rust tools, create the Dart provider registry and run the browser build harness:

```bash
rustup target add wasm32-unknown-unknown
cargo install wasm-pack --locked
bash experiments/dart-binding/run-packages.sh /path/to/openfood_binding_poc
bash experiments/wasm-binding/run.sh /path/to/openfood_binding_poc
python3 -m http.server 8000 --directory /path/to/openfood_binding_poc/build/web
```

The Web-specific entrypoint has no `dart:io` or `dart:ffi` imports. Open the served app in Chromium/Firefox and require its UI/console to report successful POC-001, POC-003, POC-004A, POC-005 and POC-006 checks. Confirm the generated `.wasm` loads successfully in browser developer tools, inspect console and network errors, and verify the deployment's MIME type, CSP and origin/CORS behavior. Run browser tests against production-mode output, not only a Dart compile. Do not mark POC-008 passed until a browser actually executes those operations.

### Python / PyO3

The ctypes baseline can be rerun with the `run.sh` command above and the Linux provider `.so` paths emitted by the Dart native-provider experiment. For the approved PyO3 candidate, pin compatible `pyo3` and async-runtime crates in a disposable experiment, build a wheel with Maturin, and test in a clean virtual environment. Cover: awaiting a Rust operation from `asyncio`; Rust awaiting a custom Python async provider; concurrent calls; Python exceptions mapped to stable Rust/Python errors; cancellation and loop shutdown; provider registration/removal while calls are in flight; and wheel import/run without Rust installed. Run the wheel test on each target OS and Python ABI before claiming PyPI packaging support.

### Swift / UniFFI

On macOS with Xcode and Swift Package Manager, generate UniFFI Swift bindings for a small Rust library that includes an async search, typed error and foreign provider protocol. Build an XCFramework for macOS and iOS simulator/device architectures; package generated Swift sources and the XCFramework in a disposable SPM package. Run `swift test` on macOS and an iOS simulator. Test an async Swift callback invoked by Rust, two isolated client instances, callback removal/in-flight completion, callback deallocation, error conversion, cancellation, and Swift 6 `Sendable` diagnostics. Verify a consumer can install and run from the package without Rust tooling.

### Kotlin / Java / UniFFI

On Linux or macOS with a JDK, Kotlin compiler, Gradle and Android NDK, generate UniFFI Kotlin bindings for async search, typed errors and a foreign provider interface. Run Gradle JVM tests and Android emulator tests for `arm64-v8a` and `x86_64`; build the AAR and Maven artifacts. Verify Java interop against the generated Kotlin API. Test async Rust-to-Kotlin provider callbacks, two isolated instances, removal/in-flight completion, error mapping, cancellation, class-loader and callback lifetimes, and installation without Rust or a compiler. The separate JNI C ABI baseline in `experiments/jvm-binding/` can be rerun while those tools are prepared.

### JavaScript / TypeScript / NAPI-RS

The local Node-API package test can be rerun with `experiments/node-binding/run.sh`. When Cargo can reach crates.io, create a separate NAPI-RS v3 experiment and compare its async calls and custom provider callbacks with the C++ baseline. Compile `index.d.ts` using `tsc --noEmit`; test callback dispatch onto the Node event loop, thrown/rejected callback errors, concurrency, removal/in-flight completion, process shutdown, and worker-thread use. Pack and install core plus OFF/USDA provider tarballs from a local registry for Linux, macOS and Windows; test each supported Node-API version and platform artifact. Keep a separate browser build/test for POC-008.

### C# / P/Invoke

On a .NET SDK host, build the existing C ABI provider libraries for each runtime identifier. Implement a disposable console/test project using `LibraryImport` or `DllImport` for ABI version, search and registration functions. Wrap native client/provider handles in `SafeHandle`; use rooted callbacks or function pointers whose lifetime extends through deregistration and in-flight calls. Run `dotnet test` for UTF-8, empty/oversized input, async task wrappers, custom managed-provider callbacks, callback errors, two client instances, removal/in-flight completion, disposal races and process shutdown. Pack the tested native libraries under NuGet `runtimes/<rid>/native/` and validate install/run with no Rust toolchain on Linux, Windows and macOS.

### Native distribution matrix

For each supported ecosystem and operating system, build signed/versioned native artifacts in CI, pack them using the ecosystem's normal package format, install them in a clean consumer with Rust tools removed from `PATH`, and run the smoke tests. Record binary architecture, ABI version, minimum OS, package size and whether a compiler is required. Test source builds separately from prebuilt-artifact installs; do not use runtime success as evidence that the package can be installed or built from source.
