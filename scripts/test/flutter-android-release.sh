#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
: "${ANDROID_HOME:?Set ANDROID_HOME to the Android SDK directory}"
if [[ $# != 2 ]]; then
    printf 'Usage: %s <NDK LLVM bin directory> <output directory>\n' "$0" >&2
    exit 2
fi

ndk_tools=$(cd -- "$1" && pwd)
bash scripts/test/dart-android-build.sh "$ndk_tools"
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
library="$target/aarch64-linux-android/release/libopenfood_dart_bridge.so"
mkdir -p "$2" "$root/target"
output=$(cd -- "$2" && pwd)
app=$(mktemp -d "$root/target/flutter-android.XXXXXXXX")
trap 'rm -rf -- "$app"' EXIT

flutter create --no-pub --platforms android --project-name openfood_flutter_example \
    --org org.openfood.sdk "$app"
cp -- examples/flutter/{pubspec.yaml,pubspec.lock,analysis_options.yaml} "$app/"
cp -R examples/flutter/lib/. "$app/lib/"
mkdir -p "$app/android/app/src/main/jniLibs/arm64-v8a"
cp -- "$library" "$app/android/app/src/main/jniLibs/arm64-v8a/"
(
    cd -- "$app"
    flutter pub get --enforce-lockfile
    flutter build apk --release --no-pub --target-platform android-arm64 \
        --dart-define=OPENFOOD_DART_LIBRARY=libopenfood_dart_bridge.so
)

apk="$app/build/app/outputs/flutter-apk/app-release.apk"
build_tools="$ANDROID_HOME/build-tools/36.0.0"
"$build_tools/zipalign" -c -P 16 4 "$apk"
"$build_tools/apksigner" verify "$apk"
unzip -p "$apk" lib/arm64-v8a/libopenfood_dart_bridge.so > "$app/packaged-library.so"
"$ndk_tools/llvm-strip" --strip-unneeded -o "$app/stripped-library.so" "$library"
cmp "$app/stripped-library.so" "$app/packaged-library.so"
cp -- "$apk" "$output/openfood-pantry-android-arm64.apk"
printf 'Built %s\n' "$output/openfood-pantry-android-arm64.apk"
