# Binding & Packaging Proof of Concept

Status: in progress, 2026-11-24. POC-001–003 passed on Linux x64; POC-004–008 remain unverified.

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
| POC-004 | Pending |
| POC-005 | Pending |
| POC-006 | Pending |
| POC-007 | Pending |
| POC-008 | Pending (browser) |

Evidence and environment: [Experiment 01 results](../experiments/dart-binding/README.md#recorded-result--2026-11-24). These results do not imply equivalent support on other platforms or languages.
