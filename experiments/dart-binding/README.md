# Dart / Rust binding and provider-package experiments

Status on Linux x64, 2026-11-24: POC-001–006 PASS; POC-007 runtime check PARTIAL; POC-008 BLOCKED. All code generated or written here is disposable experimental code, not the production SDK.

## Prerequisites

- Flutter 3.50.0-0.3.pre and Dart 3.15.0-122.0.dev.
- Rust/Cargo 1.96.0.
- `flutter_rust_bridge_codegen` 2.13.0.
- Linux desktop build dependencies for the native Flutter release build.

Install the candidate generator with:

```bash
cargo install flutter_rust_bridge_codegen --version 2.13.0 --locked
```

## Run

From the repository root, create the initial isolated app. It prints the temporary directory and normally starts the Linux Flutter UI for POC-001–003:

```bash
bash experiments/dart-binding/run.sh
```

Capture the printed app directory, then add independent Dart provider packages, generate bindings and build the Linux app:

```bash
bash experiments/dart-binding/run-packages.sh /path/to/openfood_binding_poc
```

Add two independently compiled Rust provider libraries, build the native app and run the headless acceptance harness:

```bash
bash experiments/dart-binding/run-native-packages.sh /path/to/openfood_binding_poc
```

The headless runner needs the Flutter/Dart SDK, but removes Cargo and Rust from the consumer process `PATH`. The desktop app executable itself was built successfully; this environment could not open a display, so the runtime checks use the Dart VM against the generated native library.

## Checks and recorded result

`headless-runtime.dart` checks:

- POC-001–003: Rust call, callback into Dart and awaited asynchronous callback.
- POC-004A: independent Dart provider packages, per-instance callback registry, duplicate IDs, repeated/empty/UTF-8 queries, and removal.
- POC-004B: separate Rust `cdylib`s loaded through `dart:ffi` using ABI version `1` and caller-owned byte buffers.
- POC-005: same provider ID in independent registries; removal excludes new calls while a blocked callback already in flight completes.
- POC-006: callback exception caught at the Dart edge, error envelope mapped to a Rust `anyhow::Result` error and returned to Dart.
- POC-007 runtime portion: prebuilt libraries still run with Cargo/Rust removed from runtime `PATH`.

On 2026-11-24 the Linux release build and headless runtime all passed. Directly throwing an exception from a Dart callback initially caused the FRB Rust worker to panic. Keep foreign callback errors inside an explicit result/error envelope; do not let exceptions unwind across the binding.

POC-007 remains partial because Cargokit compiled the core from source during the Flutter build (`Precompiled binaries are disabled`). A consumer installing a release package with prebuilt core binaries was not tested. POC-008 was not built: the Rust WebAssembly target, `wasm-pack` and matching Flutter Web SDK were unavailable, and network DNS prevented installation. See [the main POC report](../../docs/binding-packaging-poc.md#unresolved-blockers-and-reproducible-validation-procedures).

The full test matrix, platform limits and architectural findings are in [docs/binding-packaging-poc.md](../../docs/binding-packaging-poc.md).

## Android release APK

On a disposable project with the local provider packages and generated FRB bindings,
build the package fixture and install it into a dedicated emulator.

```bash
rustup target add x86_64-linux-android
(cd "$APP" && flutter build apk --release --no-pub --target-platform android-x64 -t lib/poc_packages.dart)
bash experiments/dart-binding/run-android-apk.sh emulator-5560 "$APP/build/app/outputs/flutter-apk/app-release.apk"
```

If the generated app registers the unused `integration_test` plugin in its release
build and Java compilation fails, remove that dev dependency from the disposable
project and run `flutter pub get --offline` before rebuilding. On memory-constrained
hosts, build first with one Gradle worker and a 1.5 GiB JVM heap. Once Gradle exits,
start the emulator with two cores and a 2 GiB guest memory limit.

For the ARM64 build, use `--target-platform android-arm64` and set
`ANDROID_ABI=arm64-v8a` when running the APK check. A translated ARM64 run on
an x64 emulator must report `primaryCpuAbi=arm64-v8a`; record it separately
from execution on an ARM64 device.

## Prebuilt Linux package archives

`bash experiments/dart-binding/prebuilt/run-linux.sh "$APP"` archives the
prebuilt Linux core and the separate providers, then installs the extracted
packages into a clean Dart consumer with Dart Pub offline. Set
`POC_HOSTED=1` to download the same archives through a disposable loopback Pub
registry. Both consumer paths exclude Rust tools. Neither path publishes packages.
