# JVM binding baseline

Status: **Java JNI C ABI baseline PASS on Linux x64; Kotlin and UniFFI unverified**, 2026-11-24.

The harness compiles `NativeProvider.java` into a local JAR, builds a C++ JNI shim, and loads the separate OFF and USDA Rust C ABI libraries by path. The Java `CompletableFuture` wrapper runs native calls asynchronously. Checks include UTF-8 (including a supplementary Unicode character), empty input, provider errors and a custom `CompletableFuture` API-shape case. The custom Java future is not a callback invoked by Rust. This is not a UniFFI test, Android package, Maven artifact or complete installable package.

Run after `experiments/dart-binding/run-native-packages.sh` has built the provider libraries. Requirements are a JDK with JNI headers and `clang++`:

```bash
bash experiments/jvm-binding/run.sh \
  /path/to/openfood_binding_poc/poc_packages/poc_native_off/native/libpoc_native_off.so \
  /path/to/openfood_binding_poc/poc_packages/poc_native_usda/native/libpoc_native_usda.so
```

The harness prints the generated JAR path. It runs the Java consumer with Cargo and Rust removed from runtime `PATH`; the native JNI and provider libraries are prebuilt separately. Recorded runtime: JDK 21 on Linux x64.

## Reproducible Kotlin / UniFFI follow-up

On a JDK/Kotlin/Gradle host with Android NDK, generate UniFFI Kotlin bindings in a disposable Rust library. Build the JVM library and Android `arm64-v8a` and `x86_64` artifacts; run Gradle JVM and emulator tests; package an AAR and Maven artifacts. Test async Rust-to-Kotlin provider callbacks, Java facade calls, independent providers, per-instance registry isolation, callback removal while a request is in flight, callback lifetime, typed errors, cancellation and install/run with Rust removed from `PATH`. Verify Java consumption of the generated Kotlin API or add a thin Java facade if required.

This machine had no `kotlinc`, Gradle or configured Android SDK, so no Kotlin/UniFFI or Android test was run. See the [binding POC report](../../docs/binding-packaging-poc.md#kotlin--java--uniffi).

## UniFFI follow-up

The [acceptance report](../../docs/binding-packaging-poc.md) records runtime evidence and prerequisites.

```bash
bash experiments/uniffi-binding/run-jvm-linux.sh
```

Run `bash experiments/uniffi-binding/run-maven-linux.sh` with Maven 3.9.12,
Kotlin 2.2.21, JNA 5.17.0 and coroutines 1.8.0 to install the generated core
JAR in a clean Maven repository and load its embedded Rust library from
both Kotlin and Java.
