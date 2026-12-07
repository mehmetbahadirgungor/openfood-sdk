# Linux Coverage Measurement Scripts

Reproducible Linux `x86_64` coverage harnesses for [docs/release-validation.md](../../../docs/release-validation.md) and [docs/testing-ci-cd-design.md](../../../docs/testing-ci-cd-design.md).

## Scripts & Approved Thresholds

| Script | Scope | Approved Threshold | Production Exclusions |
| --- | --- | --- | --- |
| [`measure_rust_prod_coverage.py`](measure_rust_prod_coverage.py) | Rust workspace crates (`openfood-types`, `openfood-provider`, `openfood-core`, `openfood-off`, `openfood-usda`, `openfood-provider-wire`, `openfood-client-wire`, `openfood-provider-native`, `openfood-dart-bridge`) | Core `>= 90%`, Adapters `>= 85%`, Wire/Native/Dart bridge `>= 80%` | Inline `#[cfg(test)]` / `#[cfg(all(test, ...))]` items, `tests/`, `benches/`, `examples/`, and `frb_generated.rs` |
| [`measure_bridge_coverage.sh`](measure_bridge_coverage.sh) | Foreign-harness Rust bridges (`openfood-csharp`, `openfood-uniffi`, `openfood-python`, `openfood-javascript`) | `>= 80%` lines per bridge (`--fail-under-lines 80`) | Compiled `--no-cfg-coverage` in isolated `CARGO_TARGET_DIR`s |
| [`measure_js_coverage.py`](measure_js_coverage.py) | Combined Node V8 + Chromium CDP across all 11 production JS/MJS files (`openfood`, `openfood-off`, `openfood-usda`) | `>= 80%` aggregate lines | Generated `/wasm/` glue (`*_bg.wasm`, `wasm/*.js`), `.d.ts`/`.d.mts`, and test files |
| [`measure_host_coverage.sh`](measure_host_coverage.sh) | Host SDKs on Linux `x86_64` (`python`, `swift`, `jvm`, `csharp`, `dart`) | `>= 80%` lines/statements per SDK | Swift `Tests/` & `OpenFoodBridge.swift`; JVM `org/openfood/sdk/internal/bridge`; Dart `lib/src/generated/` |

> **WASM limitation:** Rust-compiled `wasm32-unknown-unknown` targets (`crates/openfood-core/src/transport/browser.rs`, `bindings/javascript/src/wasm.rs`, and `bindings/provider-web/*`) cannot be source-instrumented because `profiler_builtins` is unavailable on `wasm32-unknown-unknown`. Browser runtime coverage is collected via Chromium CDP in [`measure_js_coverage.py`](measure_js_coverage.py).

## Prerequisites

- **Rust suites:** Rust toolchain (`1.96.0` per `rust-toolchain.toml`), `cargo-llvm-cov`, and `dart` on `PATH` (or `DART=/path/to/dart`).
- **JavaScript / Browser:** `node`, `npm`, TypeScript `5.9.3` (`tsc` on `PATH` or `TSC=/path/to/tsc`), `wasm-bindgen 0.2.130` (`WASM_BINDGEN` or `PATH` or `target/openfood-tools/wasm-bindgen-0.2.130/bin/wasm-bindgen`), and Chromium/Chrome (`CHROMIUM_BIN` or on `PATH`).
- **Host SDKs & Foreign Bridges (Linux `x86_64`):** Override paths via environment variables or place them on `PATH` (scripts also probe repo-local `target/openfood-tools/` automatically when present):
  - **Python:** `PYTHON` (with `coverage`), `MATURIN` (`1.10.2`), `AUDITWHEEL`
  - **Swift:** `SWIFT`, `SWIFTC`, `SWIFT_LLVM_COV`, `SWIFT_LLVM_PROFDATA` (optional `SWIFT_COMPAT_LIBDIR`)
  - **JVM:** `JAVA`, `JAVAC`, `KOTLINC`, `KOTLIN_STDLIB`, `JNA_JAR`, `COROUTINES_JAR`, `SERIALIZATION_JSON_JAR`, `SERIALIZATION_CORE_JAR`, `SERIALIZATION_PLUGIN`, `JACOCO_AGENT`, `JACOCO_CLI`
  - **.NET / C#:** `DOTNET_ROOT`, `DOTNET`, `DOTNET_COV`
  - **Dart:** `DART` (or `dart` on `PATH`)

## Exact Reproduction Commands

Run from the repository root with prerequisite tools available via `PATH` or environment variables:

```bash
# 1. Production-only Rust crates (Core >= 90%, Adapters >= 85%, Wire/Native/Dart >= 80%)
python3 scripts/test/coverage/measure_rust_prod_coverage.py

# 2. Foreign-harness Rust bridges (>= 80% per bridge; supports subset arguments: csharp uniffi python javascript)
bash scripts/test/coverage/measure_bridge_coverage.sh

# 3. JavaScript Node + Chromium browser full 11-file surface (>= 80% aggregate)
python3 scripts/test/coverage/measure_js_coverage.py

# 4. Linux host SDKs (>= 80% per SDK; supports subset arguments: python swift jvm csharp dart)
bash scripts/test/coverage/measure_host_coverage.sh
```
