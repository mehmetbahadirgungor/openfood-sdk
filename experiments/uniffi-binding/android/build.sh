#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
: "${ANDROID_HOME:?set ANDROID_HOME to the SDK directory}"
: "${JNA_JAR:?set JNA_JAR to the absolute path of JNA 5.17.0}"
: "${COROUTINES_JAR:?set COROUTINES_JAR to Kotlin coroutines 1.8.0}"
: "${GRADLE:?set GRADLE to the absolute path of Gradle 9.5.0}"
[[ $# == 1 ]] || { echo 'Usage: build.sh OUTPUT_DIRECTORY' >&2; exit 2; }
mkdir -p "$1"
output="$(cd "$1" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$root"
export CARGO_BUILD_JOBS=1
ndk="$ANDROID_HOME/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/bin"
export CARGO_TARGET_X86_64_LINUX_ANDROID_LINKER="$ndk/x86_64-linux-android24-clang"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$ndk/aarch64-linux-android24-clang"

cargo build --locked --target-dir "$work/target"
"$work/target/debug/generate" generate --library "$work/target/debug/libopenfood_poc_uniffi.so" \
  --language kotlin --out-dir "$work/generated" --no-format
bindings="$work/generated/uniffi/openfood_poc_uniffi/openfood_poc_uniffi.kt"
mkdir -p "$work/aar/jni/"{x86_64,arm64-v8a}
for target in x86_64-linux-android aarch64-linux-android; do
  cargo rustc --locked --no-default-features --lib --crate-type cdylib --target "$target" --target-dir "$work/target"
done
cp "$work/target/x86_64-linux-android/debug/libopenfood_poc_uniffi.so" "$work/aar/jni/x86_64/"
cp "$work/target/aarch64-linux-android/debug/libopenfood_poc_uniffi.so" "$work/aar/jni/arm64-v8a/"
kotlinc -cp "$JNA_JAR:$COROUTINES_JAR" "$bindings" CallbackHandles.kt -d "$work/aar/classes.jar"
printf '%s\n' '<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="org.openfood.poc.uniffi"><uses-sdk android:minSdkVersion="24" /></manifest>' > "$work/aar/AndroidManifest.xml"
touch "$work/aar/R.txt"
jar --create --no-manifest --file "$output/openfood-uniffi.aar" -C "$work/aar" .

mkdir -p "$work/consumer/src/main/java/org/openfood/poc" "$work/java"
cp "$root/android/MainActivity.java" "$work/consumer/src/main/java/org/openfood/poc/"
kotlinc -cp "$work/aar/classes.jar:$JNA_JAR:$COROUTINES_JAR" Consumer.kt \
  -d "$work/consumer/runner.jar"
kotlin_stdlib="$(dirname "$(command -v kotlinc)")/../lib/kotlin-stdlib.jar"
javac -cp "$work/consumer/runner.jar:$work/aar/classes.jar:$kotlin_stdlib" -d "$work/java" JavaConsumer.java
jar --update --file "$work/consumer/runner.jar" -C "$work/java" .
cp "$output/openfood-uniffi.aar" "$work/consumer/"
cat > "$work/consumer/settings.gradle" <<'GRADLE'
pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement { repositories { google(); mavenCentral() } }
rootProject.name = 'OpenFoodUniFfiConsumer'
GRADLE
cat > "$work/consumer/build.gradle" <<'GRADLE'
plugins { id 'com.android.application' version '9.3.1' }
android {
    namespace 'org.openfood.poc'
    compileSdk 36
    defaultConfig {
        applicationId 'org.openfood.poc'
        minSdk 24
        targetSdk 36
    }
}
dependencies {
    implementation files('openfood-uniffi.aar', 'runner.jar')
    implementation 'net.java.dev.jna:jna:5.17.0@aar'
    implementation 'org.jetbrains.kotlinx:kotlinx-coroutines-core-jvm:1.8.0'
    implementation "org.jetbrains.kotlin:kotlin-stdlib:2.2.21"
}
GRADLE
cat > "$work/consumer/src/main/AndroidManifest.xml" <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
  <application android:label="OpenFood UniFFI PoC">
    <activity android:name=".MainActivity" android:exported="true" />
  </application>
</manifest>
XML
cat > "$work/consumer/gradle.properties" <<'PROPERTIES'
org.gradle.jvmargs=-Xmx1536m -XX:MaxMetaspaceSize=512m
org.gradle.workers.max=1
org.gradle.parallel=false
android.useAndroidX=true
PROPERTIES
PATH="$(dirname "$(command -v java)"):/usr/bin:/bin" "$GRADLE" --no-daemon \
  --project-dir "$work/consumer" assembleDebug
cp "$work/consumer/build/outputs/apk/debug/"*.apk "$output/consumer.apk"
