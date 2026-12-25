#!/usr/bin/env bash
set -euo pipefail

# Build a new Flutter app that depends on the packaged Dart archives and nothing else,
# then check that the native libraries were bundled and load at run time.
#
# The desktop apps and the iOS simulator app run here. The Android and iOS device
# builds are only inspected; run them on a device to complete the check.
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
if [[ $# != 3 || ! $1 =~ ^(linux|macos|windows|android|ios-simulator|ios-device)$ ]]; then
    printf 'Usage: %s <linux|macos|windows|android|ios-simulator|ios-device> <archives> <new output directory>\n' \
        "$0" >&2
    exit 2
fi
source scripts/package/new-output-directory.sh
platform=$1
archives=$(cd -- "$2" && pwd)
openfood_new_output_directory "$3"
output=$(cd -- "$3" && pwd)
flutter=$(command -v -- "${FLUTTER:-flutter}")
python=${PYTHON:-python3}
app="$output/app"
marker='PASS Flutter app with OpenFood build hooks'

"$flutter" create --no-pub --platforms "${platform%%-*}" --project-name openfood_bundle_check \
    --org org.openfood.sdk "$app"
rm -rf -- "$app/test"
mkdir "$app/test"
cat > "$app/test/sdk_test.dart" <<'DART'
import 'package:flutter_test/flutter_test.dart';
import 'package:openfood_bundle_check/archived_providers.dart' as sdk;

void main() {
  test('packages load in flutter test', () => sdk.verifyArchiveProviders());
}
DART
for name in openfood openfood_off openfood_usda; do
    version=$(sed -n 's/^version: //p' "packages/dart/$name/pubspec.yaml")
    mkdir -p "$app/sdk/$name"
    tar -xzf "$archives/$name-$version.tar.gz" -C "$app/sdk/$name"
done
cp tests/integration/dart-packages/flutter_app.dart "$app/lib/main.dart"
cp tests/integration/dart-packages/providers.dart "$app/lib/archived_providers.dart"
cp examples/flutter/lib/pantry_provider.dart "$app/lib/"
cat > "$app/pubspec.yaml" <<'YAML'
name: openfood_bundle_check
publish_to: none
version: 1.0.0+1
environment:
  sdk: '>=3.10.0 <4.0.0'
dependencies:
  flutter: {sdk: flutter}
  openfood: {path: sdk/openfood}
  openfood_off: {path: sdk/openfood_off}
  openfood_usda: {path: sdk/openfood_usda}
dependency_overrides:
  openfood: {path: sdk/openfood}
dev_dependencies:
  flutter_test: {sdk: flutter}
flutter:
  uses-material-design: true
YAML

cd "$app"
"$flutter" pub get
if [[ $platform =~ ^(linux|macos|windows)$ ]]; then "$flutter" test --no-pub; fi
stems=(openfood_dart_bridge openfood_off_native openfood_usda_native)
expected=()
case "$platform" in
    linux)
        "$flutter" build linux --release --no-pub
        bundle=$(echo build/linux/*/release/bundle)
        for stem in "${stems[@]}"; do expected+=("$bundle/lib/lib$stem.so"); done
        program="$bundle/openfood_bundle_check"
        ;;
    windows)
        "$flutter" build windows --release --no-pub
        bundle=$(echo build/windows/*/runner/Release)
        for stem in "${stems[@]}"; do expected+=("$bundle/$stem.dll"); done
        program="$bundle/openfood_bundle_check.exe"
        ;;
    macos)
        "$flutter" build macos --release --no-pub
        bundle=build/macos/Build/Products/Release/openfood_bundle_check.app/Contents
        for stem in "${stems[@]}"; do expected+=("$bundle/Frameworks/$stem.framework/$stem"); done
        program="$bundle/MacOS/openfood_bundle_check"
        ;;
    android)
        # The template asks for an 8 GB heap, which exhausts memory on small machines.
        sed -i 's/-Xmx8G -XX:MaxMetaspaceSize=4G/-Xmx2G -XX:MaxMetaspaceSize=1G/' android/gradle.properties
        printf 'org.gradle.daemon=false\n' >> android/gradle.properties
        "$flutter" build apk --release --no-pub --target-platform android-arm64,android-x64
        apk=build/app/outputs/flutter-apk/app-release.apk
        "$python" -m zipfile -l "$apk" > "$output/apk-files.txt"
        for abi in arm64-v8a x86_64; do
            for stem in "${stems[@]}"; do grep -F "lib/$abi/lib$stem.so " "$output/apk-files.txt"; done
        done
        cp -- "$apk" "$output/openfood-bundle-check.apk"
        ;;
    ios-simulator)
        "$flutter" build ios --simulator --debug --no-pub
        bundle=build/ios/iphonesimulator/Runner.app
        ;;
    ios-device)
        "$flutter" build ios --release --no-codesign --no-pub
        bundle=build/ios/iphoneos/Runner.app
        ;;
esac
if [[ $platform == ios-* ]]; then
    for stem in "${stems[@]}"; do
        expected+=("$bundle/Frameworks/$stem.framework/$stem")
        lipo -info "$bundle/Frameworks/$stem.framework/$stem"
        xcrun vtool -show-build "$bundle/Frameworks/$stem.framework/$stem"
    done
fi
for library in "${expected[@]+"${expected[@]}"}"; do
    if [[ ! -s $library ]]; then
        printf 'Missing bundled library: %s\n' "$library" >&2
        exit 1
    fi
done

case "$platform" in
    linux|macos|windows)
        runner=()
        if [[ $platform == linux && -z ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]]; then runner=(xvfb-run -a); fi
        "${runner[@]+"${runner[@]}"}" "$program" > "$output/run.txt" 2>&1 &
        pid=$!
        for _ in {1..60}; do
            if ! kill -0 "$pid" 2>/dev/null; then break; fi
            sleep 1
        done
        kill "$pid" 2>/dev/null || true
        wait "$pid" || true
        ;;
    ios-simulator)
        selection=$("$python" "$root/experiments/ios-simulator/discover.py")
        IFS=$'\t' read -r simulator created <<< "$selection"
        cleanup() {
            xcrun simctl uninstall "$simulator" org.openfood.sdk.openfoodBundleCheck 2>/dev/null || true
            if [[ $created == true ]]; then xcrun simctl delete "$simulator" 2>/dev/null || true; fi
        }
        trap cleanup EXIT
        state=$("$python" "$root/experiments/ios-simulator/discover.py" --state "$simulator")
        if [[ $state != Booted && $state != Booting ]]; then xcrun simctl boot "$simulator"; fi
        xcrun simctl bootstatus "$simulator" -b
        app_id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$bundle/Info.plist")
        xcrun simctl install "$simulator" "$bundle"
        container=$(xcrun simctl get_app_container "$simulator" "$app_id" data)
        xcrun simctl launch "$simulator" "$app_id"
        for _ in {1..60}; do
            if [[ -s $container/tmp/openfood-flutter.txt ]]; then break; fi
            sleep 1
        done
        cp -- "$container/tmp/openfood-flutter.txt" "$output/run.txt"
        ;;
    *)
        printf 'PASS %s app contains the OpenFood libraries. It was not run.\n' "$platform"
        exit 0
        ;;
esac
cat -- "$output/run.txt"
grep -Fxq "$marker" <(tr -d '\r' < "$output/run.txt")
