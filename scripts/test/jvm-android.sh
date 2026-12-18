#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
source scripts/test/m12-tools.sh
: "${ANDROID_HOME:?Set ANDROID_HOME to the Android SDK directory}"
provider_set=${OPENFOOD_ANDROID_PROVIDERS:-both}
case "$provider_set" in core|off|usda|both) ;; *) printf '%s\n' 'Expected Android provider set core, off, usda or both.' >&2; exit 2 ;; esac
build_only=false
if [[ ${1:-} == --build-only && $# == 3 ]]; then
    build_only=true
    output=$3
    set -- "$2"
elif [[ ${1:-} != --run-only && $# -gt 1 ]]; then
    printf 'Usage: %s [AAR directory | --build-only <AAR directory> <APK output> | --run-only <APK>]\n' "$0" >&2
    exit 2
fi
if [[ $build_only == false ]]; then
    : "${ANDROID_SERIAL:?Set ANDROID_SERIAL to the device or emulator running the fixture}"
    m12_require_commands "$ANDROID_HOME/platform-tools/adb" grep
fi
adb="$ANDROID_HOME/platform-tools/adb"
build_tools="$ANDROID_HOME/build-tools/36.0.0"
m12_require_commands "$build_tools/apksigner"

run_apk() {
    local requested=$1 run primary logs crash_logs
    local args=()
    if [[ -n $requested ]]; then args=(--abi "$requested"); fi
    "$adb" -s "$ANDROID_SERIAL" install -r "${args[@]}" "$apk"
    "$adb" -s "$ANDROID_SERIAL" logcat -c || true
    run="$(date +%s)-$$-$requested"
    "$adb" -s "$ANDROID_SERIAL" shell am start -n org.openfood.sdk.fixture/.MainActivity --es run "$run"
    for attempt in {1..45}; do
        logs=$("$adb" -s "$ANDROID_SERIAL" logcat -d -s OpenFoodM10)
        crash_logs=$("$adb" -s "$ANDROID_SERIAL" logcat -d -s libc DEBUG)
        if [[ $crash_logs == *"org.openfood.sdk.fixture"* && $crash_logs == *"Fatal signal"* ]]; then
            printf '%s\n' 'Android AAR consumer crashed with native fatal signal.' "$crash_logs" "$logs" >&2
            return 1
        fi
        if [[ $logs == *"PASS Kotlin, Java and independent Android AARs $run "* ]]; then
            [[ $logs == *"SURVIVED post-close thread termination $run "* ]] || {
                printf '%s\n' 'Missing post-close thread termination survival check.' >&2
                return 1
            }
            [[ $logs == *"PASS Kotlin, Java and independent Android AARs $run $provider_set"* ]] || {
                printf '%s\n' 'The staged APK has the wrong provider set.' >&2
                return 1
            }
            sleep 1
            crash_logs=$("$adb" -s "$ANDROID_SERIAL" logcat -d -s libc DEBUG)
            if [[ $crash_logs == *"org.openfood.sdk.fixture"* && $crash_logs == *"Fatal signal"* ]]; then
                printf '%s\n' 'Android AAR consumer crashed after PASS.' "$crash_logs" "$logs" >&2
                return 1
            fi
            primary=$("$adb" -s "$ANDROID_SERIAL" shell dumpsys package org.openfood.sdk.fixture | grep -Eo 'primaryCpuAbi=[^[:space:]]+')
            if [[ -n $requested && $primary != "primaryCpuAbi=$requested" ]]; then
                printf 'Unexpected Android fixture CPU ABI %s\n' "$primary" >&2
                return 1
            fi
            printf '%s\n' "$logs" | grep -F "SURVIVED post-close thread termination $run " || true
            printf 'PASS Kotlin, Java and independent Android AARs (%s, %s)\n' "$primary" "$provider_set"
            return 0
        fi
        if [[ $logs == *"FAIL Android AAR fixture $run"* ]]; then
            printf '%s\n' "$logs" >&2
            return 1
        fi
        sleep 1
    done
    printf '%s\n' 'Android AAR consumer timed out.' "$logs" >&2
    return 1
}

run_selected_abis() {
    if [[ -z ${ANDROID_TEST_ABIS:-} ]]; then
        run_apk ''
        return
    fi
    local abi
    local -a abis
    read -r -a abis <<< "$ANDROID_TEST_ABIS"
    for abi in "${abis[@]}"; do run_apk "$abi"; done
}

if [[ ${1:-} == --run-only ]]; then
    [[ $# == 2 && -f $2 ]] || { printf '%s\n' 'Pass an existing staged APK to --run-only.' >&2; exit 2; }
    apk=$2
    "$build_tools/apksigner" verify "$apk"
    run_selected_abis
    exit
fi
: "${JNA_JAR:?Set JNA_JAR to the absolute path of the JNA jar}"
: "${COROUTINES_JAR:?Set COROUTINES_JAR to the absolute path of the coroutines jar}"
: "${SERIALIZATION_CORE_JAR:?Set SERIALIZATION_CORE_JAR to the absolute path of the Kotlin serialization runtime jar}"
: "${SERIALIZATION_JSON_JAR:?Set SERIALIZATION_JSON_JAR to the absolute path of the Kotlin JSON runtime jar}"
m12_require_commands "$build_tools/zipalign" unzip grep
gradle=$(command -v -- "${GRADLE:-gradle}")
kotlinc=$(command -v -- "${KOTLINC:-kotlinc}")
java=$(command -v -- "${JAVA:-java}")
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
if [[ $# == 1 ]]; then
    archives=$(cd -- "$1" && pwd)
else
    archives="$work/dist"
    bash scripts/package/jvm.sh --android "$archives"
fi

repo="$work/repo"
version=0.1.0
for package in openfood openfood-off openfood-usda; do
    artifact="$package-android"
    destination="$repo/io/github/mehmetbahadirgungor/$artifact/$version"
    mkdir -p "$destination"
    cp -- "$archives/$artifact-$version."{aar,pom} "$destination/"
    unzip -p "$destination/$artifact-$version.aar" classes.jar > "$work/$package.jar"
    entries=$(unzip -Z1 "$work/$package.jar")
    grep -Fxq "META-INF/$package/LICENSE-MIT" <<< "$entries"
    grep -Fxq "META-INF/$package/LICENSE-APACHE" <<< "$entries"
done

cp -R "$root/packages/jvm/tests/android" "$work/fixture"
mkdir -p "$work/fixture/src/main/assets" "$work/bin"
cp -- "$root/tests/fixtures/common/food.json" "$work/fixture/src/main/assets/"
for command in bash cat chmod cut dirname echo env grep head id ls mkdir readlink realpath sed sh tr uname xargs; do
    path=$(type -P -- "$command" || true)
    if [[ -n $path ]]; then ln -s -- "$path" "$work/bin/$command"; fi
done
ln -s -- "$java" "$work/bin/java"
(
    export PATH="$work/bin"
    if command -v cargo >/dev/null || command -v rustc >/dev/null || command -v rustup >/dev/null; then
        printf '%s\n' 'Rust tooling must be absent from the Android consumer PATH.' >&2
        exit 1
    fi
    classpath="$work/openfood.jar:$JNA_JAR:$COROUTINES_JAR:$SERIALIZATION_CORE_JAR:$SERIALIZATION_JSON_JAR"
    "$kotlinc" "$root/packages/jvm/openfood/src/test/kotlin/org/openfood/sdk/ClientConsumer.kt" \
        -jvm-target 1.8 -Werror -classpath "$classpath" -d "$work/fixture/kotlin-fixture.jar"
    "$gradle" --no-daemon --console=plain --max-workers=2 --project-dir "$work/fixture" \
        -PopenFoodRepository="$repo" -PopenFoodProviderSet="$provider_set" assembleDebug
)
apk="$work/fixture/build/outputs/apk/debug/fixture-debug.apk"
if [[ ! -f $apk ]]; then
    apks=("$work/fixture/build/outputs/apk/debug/"*.apk)
    apk=${apks[0]}
fi
"$build_tools/zipalign" -c -P 16 4 "$apk"
"$build_tools/apksigner" verify "$apk"
entries=$(unzip -Z1 "$apk")
for abi in x86_64 arm64-v8a; do
    grep -Fxq "lib/$abi/libopenfood_uniffi.so" <<< "$entries"
    for provider in off usda; do
        native="lib/$abi/libopenfood_${provider}_native.so"
        if [[ $provider_set == "$provider" || $provider_set == both ]]; then
            grep -Fxq "$native" <<< "$entries"
        elif grep -Fxq "$native" <<< "$entries"; then
            printf 'Unexpected native provider in %s APK: %s\n' "$provider_set" "$native" >&2
            exit 1
        fi
    done
done
if [[ $build_only == true ]]; then
    cp -- "$apk" "$output"
    printf 'Staged Android consumer APK (%s): %s\n' "$provider_set" "$output"
    exit
fi
run_selected_abis
