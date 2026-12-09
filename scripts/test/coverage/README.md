# Linux production coverage

These Linux x86_64 harnesses enforce the production-source thresholds in [Testing & CI/CD Design](../../../docs/testing-ci-cd-design.md).

| Command | Production scope | Minimum |
| --- | --- | ---: |
| `python3 scripts/test/coverage/measure_rust_prod_coverage.py` | Rust core, common model, provider contract, OFF and USDA adapters, wire libraries, native provider loader and both native provider entry crates, Dart bridge on native | Core and common 90%, adapters 85%, bridges 80% |
| `bash scripts/test/coverage/measure_bridge_coverage.sh` | Native C ABI, UniFFI, PyO3, and Node N-API bridges, exercised through their host consumers | 80% per bridge |
| `python3 scripts/test/coverage/measure_js_coverage.py` | Shipped handwritten and transpiled JavaScript from the core, OFF, and USDA packages, with Node and Chromium traces | 80% |
| `bash scripts/test/coverage/measure_host_coverage.sh` | Python, Swift, JVM, C#, and native and browser Dart SDKs, including independent provider wrappers | 80% per SDK |
| `python3 scripts/test/coverage/measure_wasm_coverage.py` | Rust browser transport, JavaScript and Dart browser bridges including Dart's conditional Wasm handle and API code, browser client-wire diagnostics, Web provider ABI and both provider entry crates | Transport 90%, bridges and entry crates 80% |

Run these commands from the repository root. The bridge script accepts `csharp uniffi python javascript` subsets and the host script accepts `python swift jvm csharp dart` subsets. A failed selected measurement returns nonzero. An unselected ecosystem has no effect on the exit status.

The reports require source coverage for each expected production file. They exclude test files and test-only Rust regions, generated bindings, Rust module-only files, and declarations with no executable code. JavaScript compares the installed package inventory to the source inventory and merges each V8 trace in UTF-16 units. JVM and multi-harness measurements deduplicate by source line. Dart unions native coverage with Chromium coverage resolved through Dart compiler source maps and includes the three handwritten browser bootstraps.

The Wasm harness uses the locked `minicov` runtime from the existing wasm-bindgen-test dependency. It runs the browser-transport test in Chromium. It builds isolated JavaScript and Dart Wasm SDKs and both provider modules with LLVM source instrumentation, links the test-only capture hook, and runs the browser fixtures against those modules. The pinned Rust `llvm-profdata` and `llvm-cov` read counters from the executed modules and coverage maps from their untransformed Wasm binaries. Dart's browser inventory also requires the Web provider module, browser handle implementation, and the executable Wasm-conditional parts of the registration and callback source files shared with native builds. Coverage instrumentation and the capture hook stay outside ordinary package builds. The isolated Rust build cache defaults to `target/coverage-wasm` and can be overridden with `OPENFOOD_WASM_COVERAGE_BUILD_DIR`. Each invocation creates new browser profiles and coverage reports.

## Prerequisites

- Native Rust uses the workspace-pinned toolchain, `cargo-llvm-cov`, the matching `llvm-tools` component, and Dart.
- Browser coverage uses Chromium or Chrome. Set `CHROMIUM_BIN` when needed. Browser test profiles use short temporary paths on Linux.
- Rust Wasm also uses the Rust 1.96.0 `wasm32-unknown-unknown` target and matching LLVM tools, Clang for the profiler runtime, ChromeDriver, and the `wasm-bindgen-test-runner` from wasm-bindgen 0.2.130. Set `CHROMEDRIVER` and `WASM_BINDGEN_TEST_RUNNER` when needed.
- JavaScript and Rust Wasm require TypeScript 5.9.3 via `TSC` or `PATH`, and wasm-bindgen 0.2.130 via `WASM_BINDGEN`, `PATH`, or the local tool directory. JavaScript also uses Node and npm.
- Python uses `PYTHON` with coverage installed, `MATURIN` 1.10.2, and `AUDITWHEEL`. Swift uses `SWIFT` and `SWIFTC`, the matching bundled `llvm-cov` and `llvm-profdata` or explicit `SWIFT_LLVM_COV` and `SWIFT_LLVM_PROFDATA` overrides. Linux compatibility libraries can be supplied in `SWIFT_COMPAT_LIBDIR`.
- JVM uses `JAVA`, `JAVAC`, `KOTLINC`, `KOTLIN_STDLIB`, `JNA_JAR`, `COROUTINES_JAR`, `SERIALIZATION_JSON_JAR`, `SERIALIZATION_CORE_JAR`, `SERIALIZATION_PLUGIN`, `JACOCO_AGENT` and `JACOCO_CLI`. C# uses `DOTNET_ROOT`, `DOTNET` and `DOTNET_COV`.
- Dart uses `DART` or `PATH`, and the local pub cache must contain the SDK's test dependencies and `coverage` 1.16.0. Host Dart and Rust Wasm use deterministic browser fixture responses.

For an isolated Rust build on a host with a small system temporary directory, set `TMPDIR` to an ignored local build directory with enough disk space. Run the report-parser regressions with `python3 -m unittest discover -s scripts/test/coverage`.
