# Experiment 01 — Dart/Rust asynchronous callback smoke test

Status: PASS on native Linux (2026-11-24). Scope: POC-001–003 only.

This disposable Flutter app checks a Dart-to-Rust call and a Dart-defined asynchronous mock provider callback invoked and awaited by Rust. It does not implement production SDK code, a persistent provider registry or independent packages.

## Prerequisites
- A working Flutter Linux desktop development environment (check `flutter doctor -v`).
- Rust/Cargo.
- Flutter Rust Bridge generator 2.13.0 (candidate version for this experiment, not a final project dependency).

```bash
cargo install flutter_rust_bridge_codegen --version 2.13.0 --locked
```

Run from the repository root:

```bash
bash experiments/dart-binding/run.sh
```

The script generates an isolated temporary application outside the repository using the official FRB generator, adds experimental Rust functions and a Dart test UI, regenerates bindings and starts the Linux app. No provider credentials or live API calls are needed. The temporary directory is printed for inspection and retained for debugging.

Expected UI and terminal output: `PASS POC-001/002/003`. A failed build, timeout or mismatch is not a pass. Close the app after recording the outcome.

Record Flutter, Rust and codegen versions and any errors. The generated project and build artifacts are not production sources.

References:
- https://cjycode.com/flutter_rust_bridge/quickstart
- https://cjycode.com/flutter_rust_bridge/guides/direction/rust-call-dart

## Recorded result — 2026-11-24

User-reported execution on EndeavourOS/Linux x64:
- Rust 1.96.0; Cargo 1.96.0.
- Flutter 3.50.0-0.3.pre (user branch, b77d0517a2); Dart 3.15.0-122.0.dev.
- Flutter Rust Bridge codegen 2.13.0.
- Initial generation omitted poc_roundtrip when DartFnFuture was referenced via a fully qualified path. Importing DartFnFuture directly and enabling stop_on_error resolved generation. The generated Dart API contained pocRoundtrip; Linux debug build succeeded.
- Observed runtime output: `PASS POC-001/002/003`.
- Nonfatal cursor-theme warning appeared.

The current repository script already incorporates the corrected import, stop_on_error and a generated-function check. The successful run used the manually corrected temporary project; a clean run of the current script has not been independently verified. This result establishes an asynchronous callback smoke test only, not persistent registration, independent packages, lifecycle, error propagation, mobile or web compatibility.
