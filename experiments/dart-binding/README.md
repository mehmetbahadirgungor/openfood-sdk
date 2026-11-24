# Experiment 01 — Dart/Rust asynchronous callback smoke test

Status: prepared, not executed. Scope: POC-001–003 on native Linux only.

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
