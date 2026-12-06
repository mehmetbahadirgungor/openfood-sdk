#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
: "${ANDROID_HOME:?Set ANDROID_HOME to the Android SDK directory}"
: "${ANDROID_SERIAL:?Set ANDROID_SERIAL to the device or emulator running the fixture}"
: "${JNA_JAR:?Set JNA_JAR to the absolute path of the JNA jar}"
: "${COROUTINES_JAR:?Set COROUTINES_JAR to the absolute path of the coroutines jar}"
: "${SERIALIZATION_CORE_JAR:?Set SERIALIZATION_CORE_JAR to the absolute path of the Kotlin serialization runtime jar}"
: "${SERIALIZATION_JSON_JAR:?Set SERIALIZATION_JSON_JAR to the absolute path of the Kotlin JSON runtime jar}"
gradle=$(command -v -- "${GRADLE:-gradle}")
kotlinc=$(command -v -- "${KOTLINC:-kotlinc}")
java=$(command -v -- "${JAVA:-java}")
adb="$ANDROID_HOME/platform-tools/adb"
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
    destination="$repo/org/openfood/$artifact/$version"
    mkdir -p "$destination"
    cp -- "$archives/$artifact-$version."{aar,pom} "$destination/"
    unzip -p "$destination/$artifact-$version.aar" classes.jar > "$work/$package.jar"
    entries=$(unzip -Z1 "$work/$package.jar")
    rg -qx "META-INF/$package/LICENSE-MIT" <<< "$entries"
    rg -qx "META-INF/$package/LICENSE-APACHE" <<< "$entries"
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
        -PopenFoodRepository="$repo" assembleDebug
)
apk="$work/fixture/build/outputs/apk/debug/fixture-debug.apk"
if [[ ! -f $apk ]]; then
    apks=("$work/fixture/build/outputs/apk/debug/"*.apk)
    apk=${apks[0]}
fi
"$ANDROID_HOME/build-tools/36.0.0/zipalign" -c -P 16 4 "$apk"

run_apk() {
    local requested=$1 run primary logs
    local args=()
    if [[ -n $requested ]]; then args=(--abi "$requested"); fi
    "$adb" -s "$ANDROID_SERIAL" install -r "${args[@]}" "$apk"
    run="$(date +%s)-$$-$requested"
    "$adb" -s "$ANDROID_SERIAL" shell am start -W -n org.openfood.sdk.fixture/.MainActivity --es run "$run"
    for attempt in {1..45}; do
        logs=$("$adb" -s "$ANDROID_SERIAL" logcat -d -s OpenFoodM10)
        if [[ $logs == *"PASS Kotlin, Java and independent Android AARs $run"* ]]; then
            primary=$("$adb" -s "$ANDROID_SERIAL" shell dumpsys package org.openfood.sdk.fixture | rg -o 'primaryCpuAbi=[^ ]+')
            if [[ -n $requested && $primary != "primaryCpuAbi=$requested" ]]; then
                printf 'Unexpected Android fixture CPU ABI %s\n' "$primary" >&2
                return 1
            fi
            printf 'PASS Kotlin, Java and independent Android AARs (%s)\n' "$primary"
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

if [[ -z ${ANDROID_TEST_ABIS:-} ]]; then
    run_apk ''
    exit
fi
read -r -a abis <<< "$ANDROID_TEST_ABIS"
for abi in "${abis[@]}"; do
    run_apk "$abi"
done
