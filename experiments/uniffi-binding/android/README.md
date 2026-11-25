# UniFFI Android AAR experiment

This consumer installs an APK built against a prebuilt AAR. The AAR includes
generated Kotlin bindings and the Rust library for x86_64 and arm64-v8a.
The APK exercises the Kotlin and Java consumers and emits a single acceptance
marker after both finish.

Build on Linux x64 with Rust 1.96.0, Android SDK 36, NDK 28.2.13676358,
Gradle 9.5.0, Kotlin 2.2.21, and OpenJDK 17. Set `ANDROID_HOME`, `GRADLE`
to the executable, `JNA_JAR` to JNA 5.17.0 and `COROUTINES_JAR` to
coroutines 1.8.0. Put `kotlinc` on PATH and install the two Android Rust targets.

```bash
rustup target add x86_64-linux-android aarch64-linux-android
bash experiments/uniffi-binding/android/build.sh /tmp/openfood-uniffi-android
```

After Gradle exits, start a dedicated emulator or connect an authorized device.
Set `ANDROID_ABI` to the ABI to verify and run the consumer.

```bash
ANDROID_PACKAGE=org.openfood.poc \
ANDROID_LOG_TAG=OpenFoodPoC \
ANDROID_PASS_MARKER='PASS Kotlin and Java consumed prebuilt UniFFI AAR' \
ANDROID_ABI=x86_64 \
bash experiments/dart-binding/run-android-apk.sh SERIAL /tmp/openfood-uniffi-android/consumer.apk
```

Android API 36 executed the x64 path directly. The ARM64 variant ran on the
same x64 emulator with Android's native translation layer. The install check
requires Android to report the selected primary ABI.

The Kotlin and Java harnesses exercise a shared client from four OS threads.
Both runtimes verify removal, in-flight retention and cancellation. On removal the harness observes the generated UniFFI callback handle count return to its starting value. The desktop JVM also runs a weak-reference GC probe.
