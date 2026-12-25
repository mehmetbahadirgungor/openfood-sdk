#!/usr/bin/env bash
set -euo pipefail

# Build the iOS libraries for the Dart packages and stage them by package and platform.
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
if [[ $# != 1 || $(uname -s) != Darwin ]]; then
    printf 'Usage on macOS: %s <natives directory>\n' "$0" >&2
    exit 2
fi

mkdir -p "$1"
output=$(cd -- "$1" && pwd)
source scripts/package/remap-rustflags.sh
# Flutter wraps each library in a framework, and rewrites its install name to match.
openfood_append_rustflags -C link-arg=-Wl,-headerpad_max_install_names
# Flutter declares a minimum of iOS 13 to 15 for these frameworks, depending on its version.
# A library must not require a newer system than its framework declares.
export IPHONEOS_DEPLOYMENT_TARGET=13.0
target=${CARGO_TARGET_DIR:-target}

for platform in 'ios_arm64 aarch64-apple-ios iphoneos arm64' \
    'iossimulator_arm64 aarch64-apple-ios-sim iphonesimulator arm64' \
    'iossimulator_x64 x86_64-apple-ios iphonesimulator x86_64'; do
    read -r directory triple sdk arch <<< "$platform"
    SDKROOT=$(xcrun --sdk "$sdk" --show-sdk-path) cargo build --locked --release --target "$triple" \
        -p openfood-dart-bridge -p openfood-off-native -p openfood-usda-native
    for library in 'openfood dart_bridge' 'openfood_off off_native' 'openfood_usda usda_native'; do
        read -r package suffix <<< "$library"
        name="libopenfood_$suffix.dylib"
        lib="$output/$package/$directory/$name"
        mkdir -p "${lib%/*}"
        cp -- "$target/$triple/release/$name" "$lib"
        test "$(lipo -archs "$lib")" = "$arch"
        load_commands=$(otool -l "$lib")
        # A device library reports platform 2, and a simulator library platform 7.
        expected=2
        if [[ $sdk == iphonesimulator ]]; then expected=7; fi
        awk -v expected="$expected" '
            $1 == "platform" { platform = $2 }
            $1 == "minos" { minimum = $2 }
            END { exit !(platform == expected && minimum == "13.0") }
        ' <<< "$load_commands" || {
            printf 'Unexpected platform or minimum version in %s\n' "$lib" >&2
            exit 1
        }
    done
done
printf '%s\n' 'PASS iOS device and simulator Dart core and provider libraries'
