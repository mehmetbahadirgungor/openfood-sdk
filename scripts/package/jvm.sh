#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/package/remap-rustflags.sh
source scripts/package/native-platform.sh
source scripts/package/new-output-directory.sh
root=$PWD
platform=jvm
packaging=jar
jvm_target=17
if [[ ${1:-} == --android ]]; then
    shift
    platform=android
    packaging=aar
    jvm_target=1.8
fi
if [[ $# != 1 ]]; then
    printf 'Usage: %s [--android] <new-output-directory>\n' "$0" >&2
    exit 2
fi
openfood_new_output_directory "$1"
output=$(cd -- "$1" && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
: "${JNA_JAR:?Set JNA_JAR to the absolute path of the JNA jar}"
: "${COROUTINES_JAR:?Set COROUTINES_JAR to the absolute path of the coroutines jar}"
: "${SERIALIZATION_JSON_JAR:?Set SERIALIZATION_JSON_JAR to the absolute path of the Kotlin JSON runtime jar}"
: "${SERIALIZATION_CORE_JAR:?Set SERIALIZATION_CORE_JAR to the absolute path of the Kotlin serialization runtime jar}"
: "${SERIALIZATION_PLUGIN:?Set SERIALIZATION_PLUGIN to the absolute path of the Kotlin serialization compiler plugin}"
kotlinc=${KOTLINC:-kotlinc}
jar=${JAR:-jar}
openfood_native_platform
separator=:
if [[ $native_os == win ]]; then separator=';'; fi
os=$jna_os; prefix=$lib_prefix; suffix=$lib_suffix; resource=$jna_resource
version=0.1.0
runtime=$(openfood_native_path "$JNA_JAR")$separator$(openfood_native_path "$COROUTINES_JAR")$separator$(openfood_native_path "$SERIALIZATION_JSON_JAR")$separator$(openfood_native_path "$SERIALIZATION_CORE_JAR")
printf 'Manifest-Version: 1.0\nImplementation-Version: %s\n' "$version" > "$work/manifest"

cargo build --locked --release -p openfood-uniffi -p openfood-off-native -p openfood-usda-native
cargo build --locked -p openfood-uniffi --features bindgen --bin openfood-bindgen
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
generated="$work/generated"
binding_config=()
if [[ $platform == android ]]; then
    binding_config=(--config "$root/scripts/package/uniffi-android.toml")
fi
"$target/debug/openfood-bindgen$exe_suffix" generate "$target/release/${prefix}openfood_uniffi.$suffix" \
    --language kotlin --out-dir "$generated" --no-format ${binding_config[@]+"${binding_config[@]}"}

if [[ $platform == android ]]; then
    : "${ANDROID_HOME:?Set ANDROID_HOME to the Android SDK directory}"
    ndk=${ANDROID_NDK_HOME:-$ANDROID_HOME/ndk/28.2.13676358}
    case "$os" in
        linux) ndk_bin="$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin" ;;
        darwin) ndk_bin="$ndk/toolchains/llvm/prebuilt/darwin-x86_64/bin" ;;
        *) printf '%s\n' 'Android AAR builds require a Linux or macOS host.' >&2; exit 1 ;;
    esac
    export CC_x86_64_linux_android="$ndk_bin/x86_64-linux-android24-clang"
    export CC_aarch64_linux_android="$ndk_bin/aarch64-linux-android24-clang"
    export AR_x86_64_linux_android="$ndk_bin/llvm-ar"
    export AR_aarch64_linux_android="$ndk_bin/llvm-ar"
    export CARGO_TARGET_X86_64_LINUX_ANDROID_LINKER="$CC_x86_64_linux_android"
    export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$CC_aarch64_linux_android"
    (
        # Prevent Bionic API 24+ dlclose() from unmapping Rust cdylibs while
        # live threads retain pthread_key TLS destructors.
        openfood_append_rustflags -C link-arg=-Wl,-z,nodelete
        for triplet in x86_64-linux-android aarch64-linux-android; do
            cargo build --locked --release --target "$triplet" \
                -p openfood-uniffi -p openfood-off-native -p openfood-usda-native
        done
    )
fi

write_pom() {
    local name=$1 description=$2 core=$3
    local artifact="$name-$platform"
    local pom="$output/$artifact-$version.pom"
    cat > "$pom" <<POM
<project xmlns="http://maven.apache.org/POM/4.0.0" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
  xsi:schemaLocation="http://maven.apache.org/POM/4.0.0 https://maven.apache.org/xsd/maven-4.0.0.xsd">
  <modelVersion>4.0.0</modelVersion>
  <groupId>io.github.mehmetbahadirgungor</groupId>
  <artifactId>$artifact</artifactId>
  <version>$version</version>
  <packaging>$packaging</packaging>
  <name>$description</name>
  <description>$description</description>
  <url>https://github.com/mehmetbahadirgungor/openfood-sdk</url>
  <licenses>
    <license><name>MIT</name><url>https://opensource.org/license/mit</url></license>
    <license><name>Apache-2.0</name><url>https://www.apache.org/licenses/LICENSE-2.0</url></license>
  </licenses>
  <developers>
    <developer><id>mehmetbahadirgungor</id><name>OpenFood SDK contributors</name><url>https://github.com/mehmetbahadirgungor/openfood-sdk</url></developer>
  </developers>
  <scm>
    <url>https://github.com/mehmetbahadirgungor/openfood-sdk</url>
    <connection>scm:git:https://github.com/mehmetbahadirgungor/openfood-sdk.git</connection>
    <developerConnection>scm:git:https://github.com/mehmetbahadirgungor/openfood-sdk.git</developerConnection>
  </scm>
  <dependencies>
POM
    if [[ $core == yes ]]; then
        cat >> "$pom" <<'POM'
    <dependency><groupId>org.jetbrains.kotlin</groupId><artifactId>kotlin-stdlib</artifactId><version>2.2.21</version></dependency>
    <dependency><groupId>org.jetbrains.kotlinx</groupId><artifactId>kotlinx-coroutines-core-jvm</artifactId><version>1.8.0</version></dependency>
    <dependency><groupId>org.jetbrains.kotlinx</groupId><artifactId>kotlinx-serialization-json-jvm</artifactId><version>1.9.0</version></dependency>
POM
        cat >> "$pom" <<POM
    <dependency><groupId>net.java.dev.jna</groupId><artifactId>jna</artifactId><version>5.17.0</version><type>$packaging</type></dependency>
POM
    else
        cat >> "$pom" <<POM
    <dependency><groupId>io.github.mehmetbahadirgungor</groupId><artifactId>openfood-$platform</artifactId><version>$version</version><type>$packaging</type></dependency>
POM
    fi
    printf '  </dependencies>\n</project>\n' >> "$pom"
}

android_archive() {
    local name=$1 rust_library=$2 destination=$3 artifact=$4
    local abi triplet library alignments alignment dynamic manifest_package=org.openfood.sdk permission=''
    for abi in x86_64 arm64-v8a; do
        case "$abi" in x86_64) triplet=x86_64-linux-android ;; arm64-v8a) triplet=aarch64-linux-android ;; esac
        library="$target/$triplet/release/lib$rust_library.so"
        alignments=$("$ndk_bin/llvm-readelf" -lW "$library" | awk '$1 == "LOAD" { print $NF }')
        if [[ -z $alignments ]]; then printf 'Missing ELF load segments in %s\n' "$library" >&2; return 1; fi
        while IFS= read -r alignment; do
            if (( alignment < 16384 )); then printf 'Unsupported ELF alignment in %s\n' "$library" >&2; return 1; fi
        done <<< "$alignments"
        dynamic=$("$ndk_bin/llvm-readelf" -d "$library")
        if ! grep -Eq '\(FLAGS_1\).*NODELETE' <<< "$dynamic"; then
            printf 'Missing DF_1_NODELETE in %s\n' "$library" >&2
            return 1
        fi
        mkdir -p "$destination/archive/jni/$abi"
        cp -- "$library" "$destination/archive/jni/$abi/"
    done
    if [[ $name == openfood ]]; then
        permission='<uses-permission android:name="android.permission.INTERNET" />'
        cat > "$destination/archive/proguard.txt" <<'PROGUARD'
-keep class org.openfood.sdk.internal.bridge.** { *; }
-keep class org.openfood.sdk.** { *; }
-keep class com.sun.jna.** { *; }
-keep class * implements com.sun.jna.Library { *; }
-keep class * implements com.sun.jna.Callback { *; }
-keepclassmembers class * extends com.sun.jna.Structure { *; }
-dontwarn java.awt.**
PROGUARD
    else
        manifest_package+=".${name#openfood-}"
    fi
    printf '<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="%s">\n<uses-sdk android:minSdkVersion="24" />\n%s\n</manifest>\n' \
        "$manifest_package" "$permission" > "$destination/archive/AndroidManifest.xml"
    touch "$destination/archive/R.txt"
    "$jar" --create --file "$destination/archive/classes.jar" -C "$destination/classes" .
    "$jar" --create --no-manifest --file "$artifact" -C "$destination/archive" .
}

copy_licenses() {
    local directory="$1/META-INF/$2"
    mkdir -p "$directory"
    cp -- LICENSE-MIT LICENSE-APACHE THIRD_PARTY_NOTICES.txt "$directory/"
}

pack() {
    local name=$1 rust_library=$2 description=$3
    local destination="$work/$name" core=no
    local artifact="$output/$name-$platform-$version.$packaging"
    local sources=("$root/packages/jvm/$name/src/main/kotlin")
    local compiler_classpath=$runtime
    mkdir -p "$destination/classes"
    if [[ $name == openfood ]]; then
        core=yes
        sources+=("$generated")
    else
        compiler_classpath+="$separator$(openfood_native_path "$work/openfood/classes")"
    fi
    "$kotlinc" "${sources[@]}" -jvm-target "$jvm_target" -Werror -classpath "$compiler_classpath" \
        -Xplugin="$(openfood_native_path "$SERIALIZATION_PLUGIN")" -d "$destination/classes"
    copy_licenses "$destination/classes" "$name"
    if [[ $platform == android ]]; then
        android_archive "$name" "$rust_library" "$destination" "$artifact"
    else
        if [[ -n ${OPENFOOD_JVM_NATIVES_DIR:-} && -d "$OPENFOOD_JVM_NATIVES_DIR/$name" ]]; then
            cp -R -- "$OPENFOOD_JVM_NATIVES_DIR/$name/." "$destination/classes/"
        fi
        mkdir -p "$destination/classes/$resource"
        cp -- "$target/release/${prefix}${rust_library}.$suffix" "$destination/classes/$resource/"
        "$jar" --create --manifest "$work/manifest" --file "$artifact" -C "$destination/classes" .
    fi
    mkdir -p "$destination/sources-stage" "$destination/javadoc-stage"
    cp -R -- "$root/packages/jvm/$name/src/main/kotlin/." "$destination/sources-stage/"
    if [[ $name == openfood ]]; then
        cp -R -- "$generated/." "$destination/sources-stage/"
    fi
    copy_licenses "$destination/sources-stage" "$name"
    copy_licenses "$destination/javadoc-stage" "$name"
    "$jar" --create --manifest "$work/manifest" --file "$output/$name-$platform-$version-sources.jar" -C "$destination/sources-stage" .
    printf 'API documentation for %s is published at https://github.com/mehmetbahadirgungor/openfood-sdk\n' "$name-$platform" \
        > "$destination/javadoc-stage/README.txt"
    "$jar" --create --manifest "$work/manifest" --file "$output/$name-$platform-$version-javadoc.jar" -C "$destination/javadoc-stage" .
    write_pom "$name" "$description" "$core"
    printf '%s\n' "$artifact"
}

if [[ $platform == android ]]; then
    target_label=Android
else
    target_label=JVM
fi
pack openfood openfood_uniffi "OpenFood SDK for $target_label"
pack openfood-off openfood_off_native "Open Food Facts for the OpenFood $target_label SDK"
pack openfood-usda openfood_usda_native "USDA FoodData Central for the OpenFood $target_label SDK"
