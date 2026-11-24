# Binding & Packaging Proof of Concept

Status: in progress, 2026-11-24. POC-001–003 passed on Linux x64; POC-004A and POC-004B passed on Linux x64; POC-005–008 remain unverified.

| ID | Acceptance criterion |
|---|---|
| POC-001 | Dart calls Rust and receives the expected result. |
| POC-002 | Rust invokes a callback implemented in Dart. |
| POC-003 | An asynchronous Dart callback is awaited in Rust and its result is returned to Dart. |
| POC-004 | Independently installed provider packages register with the same core instance without relying on unstable Rust ABI. |
| POC-005 | Provider registration/removal and in-flight operations have safe lifecycle semantics. |
| POC-006 | Errors cross the language boundary safely and predictably. |
| POC-007 | A consumer can install a native SDK without installing Rust. |
| POC-008 | Browser WebAssembly builds and executes the supported core operations. |

Start with Rust and Dart/Flutter, then Python, Swift, Kotlin/Java, JavaScript/TypeScript and C#. The candidate technologies are those listed in the MVP scope. Validate each ecosystem independently.

Keep experimental code under `experiments/` and out of the production SDK. For the first experiment, use the official Flutter Rust Bridge generator with matched Rust/Dart runtime versions. Run on native Linux before testing browser or mobile targets. The first experiment covers POC-001–003 only. See [experiment instructions](../experiments/dart-binding/README.md).

Do not treat a callback smoke test as proof of persistent provider registration, independent package distribution or safe cancellation. Subsequent experiments must verify these separately. Record toolchain versions and actual test outcomes.

## Experiment results

| ID | Native Dart/Linux x64 status |
|---|---|
| POC-001 | PASS — Dart to Rust echo |
| POC-002 | PASS — Rust invokes Dart callback |
| POC-003 | PASS — Rust awaits asynchronous Dart callback |
| POC-004A | PASS — separate local Dart packages, retained callbacks, repeated queries and basic registration/removal |
| POC-004B | PASS — two independently compiled native Rust libraries, C ABI via Dart FFI, same Rust registry |
| POC-005 | Pending |
| POC-006 | Pending |
| POC-007 | Pending |
| POC-008 | Pending (browser) |

Evidence and environment: [Experiment 01 results](../experiments/dart-binding/README.md#recorded-result--2026-11-24). These results do not imply equivalent support on other platforms or languages.

### Experiment 02 — 2026-11-24
User ran experiments/dart-binding/run-packages.sh on the existing Linux x64 Flutter experiment. Both local path packages resolved, bindings generated, native app built, and runtime printed `PASS POC-004A: separate Dart packages and retained callbacks`. The test covers basic registration, repeated queries and removal. It does not verify separately compiled Rust provider libraries, registry publication, in-flight removal, safe cancellation or cross-platform support.

### Experiment 03 — 2026-11-24
User ran experiments/dart-binding/run-native-packages.sh on Linux x64. Both Rust cdylibs were compiled separately, the Flutter application built, and runtime printed `PASS POC-004B: separate native Rust providers via Dart FFI`. The experiment verified repeated queries (ASCII, UTF-8 and empty strings), C-compatible buffer exchange, ABI version checks on the successful path, registration and removal using a shared core registry. Provider libraries were manually built and loaded using explicit paths, with Dart forwarding callbacks into each library. This is not a direct Rust-to-Rust dynamic plugin test, proof of production async HTTP providers, automatic native asset distribution, or evidence of other platform compatibility. POC-007 remains pending.
