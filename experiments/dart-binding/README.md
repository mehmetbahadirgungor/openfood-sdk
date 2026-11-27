# Dart / Rust binding and provider-package experiments

The Linux x64 runtime checks and hosted prebuilt package probe passed. Flutter Web passed in Chromium and Firefox. These fixtures are disposable experiments.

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

Cargokit compiled the original Flutter Linux producer from source. A separate consumer installed prebuilt archives without Rust on PATH. The Web fixture installs the generated bindings and WebAssembly from hosted Pub before running a CDN-free release build. See the [main PoC report](../../docs/binding-packaging-poc.md) for the evidence and remaining platform gaps.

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

`bash experiments/dart-binding/prebuilt/run.sh "$APP"` archives the
prebuilt Linux core and the separate providers, then installs the extracted
packages into a clean Dart consumer with Dart Pub offline. Set
`POC_HOSTED=1` to download the same archives through a disposable loopback Pub
registry. Both consumer paths exclude Rust tools. Neither path publishes packages.

## Portable hosted Pub and iOS simulator

Run `bash experiments/dart-binding/prebuilt/build-and-run.sh` with Dart
3.14.1, Rust 1.96.0 and the FRB 2.13.0 generator. The consumer downloads the
core and both provider packages, then tests its main isolate and three workers.
The pinned toolchains and desktop runner selection are in the
`binding-poc-native.yml` workflow.

On an Apple silicon macOS runner with Xcode, run
`bash experiments/dart-binding/run-ios-simulator.sh` for the source-built
Flutter fixture. The shared `experiments/ios-simulator/discover.py` helper reads
`xcrun simctl` JSON, reuses a compatible iOS simulator, or creates one from the
installed device types and runtimes. The app writes its acceptance marker into
the simulator data container and also logs it to the console. Set
`POC_IOS_SIMULATOR_UDID` to reuse a selected simulator across fixtures.

`bash experiments/dart-binding/run-ios-prebuilt-simulator.sh` separately builds
the Rust static library, packages it with generated Dart bindings as a hosted
Pub iOS plugin, and builds a clean Flutter consumer with `cargo`, `rustc`, and
`rustup` removed from `PATH`. The consumer then installs and runs in the iOS
simulator.

Run `bash experiments/dart-binding/prebuilt/test-rust-free-path.sh` for the
local PATH regression fixture. It covers multiple installations, executable
and directory symlinks, stale Bash command hashes, and retained Flutter,
Xcode, and CocoaPods commands without starting an iOS build.

`bash experiments/dart-binding/prebuilt/run-macos-x64.sh` packages and runs the
x64 macOS consumer through Rosetta on an Apple silicon Mac. This checks the
x64 package path with translated execution; it is not a native Intel Mac run.
The Codemagic workflow in the repository root shares the selected simulator
across the Flutter and standalone Rust iOS fixtures. It leaves standalone
Rust Android ARM64 pending because Android emulators cannot run on Codemagic's
macOS M2 VM. See the
[POC-007 matrix](../../docs/binding-packaging-poc.md#current-poc-007-target-acceptance-matrix)
and [Codemagic manual setup](../../docs/binding-packaging-poc.md#codemagic-manual-setup).

## Android APK from prebuilt Pub packages

Build the producer for Android x64 and ARM64 as above. Pass the matching
generated Dart bindings and both shared libraries from the same generator run
to the consumer harness. FRB detects stale native libraries at runtime by
checking the binding content hash.

```bash
LIBS="$APP/build/rust_lib_openfood_binding_poc/jniLibs/release"
bash experiments/dart-binding/prebuilt/run-android.sh "$APP" \
  "$LIBS/x86_64/librust_lib_openfood_binding_poc.so" \
  "$LIBS/arm64-v8a/librust_lib_openfood_binding_poc.so" \
  /tmp/openfood-flutter-prebuilt.apk
ANDROID_ABI=x86_64 bash experiments/dart-binding/run-android-apk.sh SERIAL /tmp/openfood-flutter-prebuilt.apk
ANDROID_ABI=arm64-v8a bash experiments/dart-binding/run-android-apk.sh SERIAL /tmp/openfood-flutter-prebuilt.apk
```

The clean Flutter consumer downloads the generated core and two providers from
a disposable hosted Pub registry. It stages each prebuilt shared library under
its Android ABI. Flutter and Gradle build the release APK with Cargo and rustc
absent from PATH. The ARM64 runtime probe uses the emulator's translation layer.
