#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/package/remap-rustflags.sh
source scripts/package/new-output-directory.sh
root=$PWD
if [[ $# != 1 ]]; then
    printf 'Usage: %s <new-output-directory>\n' "$0" >&2
    exit 2
fi
openfood_new_output_directory "$1"
output=$(cd -- "$1" && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
case "$(uname -s)" in
    Linux) suffix=so ;;
    Darwin)
        suffix=dylib
        export MACOSX_DEPLOYMENT_TARGET=13.0 IPHONEOS_DEPLOYMENT_TARGET=16.0
        ;;
    *) printf '%s\n' 'SwiftPM packaging requires Linux or macOS.' >&2; exit 1 ;;
esac

cargo build --locked --release -p openfood-uniffi -p openfood-off-native -p openfood-usda-native
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
bindgen=${OPENFOOD_M12_BINDGEN:-$target/debug/openfood-bindgen}
if [[ -z ${OPENFOOD_M12_BINDGEN:-} ]]; then
    cargo build --locked -p openfood-uniffi --features bindgen --bin openfood-bindgen
fi
"$bindgen" generate "$target/release/libopenfood_uniffi.$suffix" \
    --language swift --out-dir "$work/generated" --no-format

packages=(openfood openfood-off openfood-usda)
for package in "${packages[@]}"; do
    destination="$work/$package"
    mkdir -p -- "$destination"
    cp -- "$root/packages/swift/$package/Package.swift" "$root/packages/swift/$package/README.md" \
        "$root/LICENSE-MIT" "$root/LICENSE-APACHE" "$root/THIRD_PARTY_NOTICES.txt" "$destination/"
    cp -R -- "$root/packages/swift/$package/Sources" "$destination/"
    if [[ -n ${OPENFOOD_SWIFT_REMOTE_BASE:-} ]]; then
        base=${OPENFOOD_SWIFT_REMOTE_BASE%/}
        python3 - "$destination/Package.swift" "$base" <<'PY'
from pathlib import Path
import sys

manifest = Path(sys.argv[1])
base = sys.argv[2]
text = manifest.read_text(encoding="utf-8")
text = text.replace('.package(path: "../openfood")', f'.package(url: "{base}/openfood", from: "0.1.0")')
manifest.write_text(text, encoding="utf-8")
PY
    fi
done
mkdir -p "$work/openfood/Sources/OpenFoodBridge"
cp -- "$work/generated/OpenFoodBridge.swift" "$work/openfood/Sources/OpenFoodBridge/"

mkdir -p "$work/headers"/{OpenFoodBridgeFFI,OpenFoodOffNative,OpenFoodUsdaNative}
cp -- "$work/generated/OpenFoodBridgeFFI.h" "$work/headers/OpenFoodBridgeFFI/"
cp -- "$work/generated/OpenFoodBridgeFFI.modulemap" "$work/headers/OpenFoodBridgeFFI/module.modulemap"
printf '%s\n' 'const char *openfood_off_native_path_v1(void);' > "$work/headers/OpenFoodOffNative/OpenFoodOffNative.h"
printf '%s\n' 'const char *openfood_usda_native_path_v1(void);' > "$work/headers/OpenFoodUsdaNative/OpenFoodUsdaNative.h"

module_map() {
    local module=$1
    local prefix=${2:-}
    printf '%smodule %s {\n    header "%s.h"\n    export *\n}\n' "$prefix" "$module" "$module"
}

linux_package() {
    local package=$1 module=$2 library=$3 pc_name=$4
    local destination="$work/$package"
    mkdir -p "$destination/Sources/$module" "$destination/Native/lib/pkgconfig"
    cp -- "$work/headers/$module/$module.h" "$destination/Sources/$module/"
    module_map "$module" > "$destination/Sources/$module/module.modulemap"
    cp -- "$target/release/lib$library.so" "$destination/Native/lib/"
    cat > "$destination/Native/lib/pkgconfig/$pc_name.pc" <<PC
libdir=\${pcfiledir}/..
Name: $pc_name
Description: Prebuilt OpenFood SwiftPM native dependency
Version: 0.1.0
Libs: -L\${libdir} -Wl,-rpath,\${libdir} -l$library
PC
}

apple_framework() {
    local module=$1 platform=$2 minimum=$3 library=$4 plist_platform=$5
    local framework="$work/$platform/$module.framework"
    local contents="$framework"
    local install_path="@rpath/$module.framework/$module"
    local plist_path
    local min_key=MinimumOSVersion
    if [[ $platform == macos ]]; then
        contents="$framework/Versions/A"
        install_path="@rpath/$module.framework/Versions/A/$module"
        min_key=LSMinimumSystemVersion
        mkdir -p "$contents/Resources"
        ln -s A "$framework/Versions/Current"
        for entry in "$module" Headers Modules Resources; do
            ln -s "Versions/Current/$entry" "$framework/$entry"
        done
        plist_path="$contents/Resources/Info.plist"
    else
        plist_path="$contents/Info.plist"
    fi
    mkdir -p "$contents/Headers" "$contents/Modules"
    cp -- "$library" "$contents/$module"
    xcrun install_name_tool -id "$install_path" "$contents/$module"
    cp -- "$work/headers/$module/$module.h" "$contents/Headers/"
    module_map "$module" 'framework ' > "$contents/Modules/module.modulemap"
    cat > "$plist_path" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleExecutable</key><string>$module</string>
    <key>CFBundleIdentifier</key><string>org.openfood.sdk.$module</string>
    <key>CFBundleName</key><string>$module</string>
    <key>CFBundlePackageType</key><string>FMWK</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleSupportedPlatforms</key><array><string>$plist_platform</string></array>
    <key>$min_key</key><string>$minimum</string>
</dict></plist>
PLIST
    /usr/bin/codesign --force --sign - "$framework"
}

if [[ $suffix == so ]]; then
    linux_package openfood OpenFoodBridgeFFI openfood_uniffi openfood-swift-core
    linux_package openfood-off OpenFoodOffNative openfood_off_native openfood-swift-off
    linux_package openfood-usda OpenFoodUsdaNative openfood_usda_native openfood-swift-usda
else
    host_triplet=$(rustc --print host-tuple)
    host_triplet=${host_triplet%$'\r'}
    slice_root="$work/slices"
    # Reuse the host release build above for the matching macOS slice (re-linking only the two
    # provider cdylibs with -headerpad_max_install_names so dependencies are never recompiled).
    mkdir -p "$slice_root/$host_triplet/release"
    cp -- "$target/release/libopenfood_uniffi.a" "$slice_root/$host_triplet/release/"
    for provider_pkg in openfood-off-native openfood-usda-native; do
        cargo rustc --locked --release -p "$provider_pkg" -- -C link-arg=-Wl,-headerpad_max_install_names
        provider_lib="lib${provider_pkg//-/_}.dylib"
        cp -- "$target/release/$provider_lib" "$slice_root/$host_triplet/release/"
    done
    openfood_append_rustflags -C link-arg=-Wl,-headerpad_max_install_names
    for triplet in aarch64-apple-darwin x86_64-apple-darwin aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios; do
        if [[ $triplet == "$host_triplet" ]]; then
            continue
        fi
        case "$triplet" in
            *darwin) sdk=macosx ;;
            aarch64-apple-ios) sdk=iphoneos ;;
            *) sdk=iphonesimulator ;;
        esac
        SDKROOT=$(xcrun --sdk "$sdk" --show-sdk-path) cargo build --locked --release --target "$triplet" \
            -p openfood-uniffi -p openfood-off-native -p openfood-usda-native
        mkdir -p "$slice_root/$triplet/release"
        cp -- "$target/$triplet/release/libopenfood_uniffi.a" \
            "$target/$triplet/release/libopenfood_off_native.dylib" \
            "$target/$triplet/release/libopenfood_usda_native.dylib" \
            "$slice_root/$triplet/release/"
        if [[ ${OPENFOOD_SWIFT_CLEAN_TARGETS:-0} == 1 ]]; then
            rm -rf -- "$target/$triplet"
        fi
    done
    mkdir -p "$work/universal"/{macos,sim}
    apple_universal() {
        local file=$1
        xcrun lipo -create "$slice_root/aarch64-apple-darwin/release/$file" "$slice_root/x86_64-apple-darwin/release/$file" \
            -output "$work/universal/macos/$file"
        xcrun lipo -create "$slice_root/aarch64-apple-ios-sim/release/$file" "$slice_root/x86_64-apple-ios/release/$file" \
            -output "$work/universal/sim/$file"
    }

    apple_universal libopenfood_uniffi.a
    core_headers="$work/headers/OpenFoodBridgeFFI"
    mkdir -p "$work/openfood/Native"
    xcodebuild -create-xcframework \
        -library "$work/universal/macos/libopenfood_uniffi.a" -headers "$core_headers" \
        -library "$slice_root/aarch64-apple-ios/release/libopenfood_uniffi.a" -headers "$core_headers" \
        -library "$work/universal/sim/libopenfood_uniffi.a" -headers "$core_headers" \
        -output "$work/openfood/Native/OpenFoodBridgeFFI.xcframework"

    apple_provider() {
        local package=$1 module=$2 file=$3
        apple_universal "$file"
        apple_framework "$module" macos 13.0 "$work/universal/macos/$file" MacOSX
        apple_framework "$module" ios 16.0 "$slice_root/aarch64-apple-ios/release/$file" iPhoneOS
        apple_framework "$module" sim 16.0 "$work/universal/sim/$file" iPhoneSimulator
        mkdir -p "$work/$package/Native"
        xcodebuild -create-xcframework \
            -framework "$work/macos/$module.framework" \
            -framework "$work/ios/$module.framework" \
            -framework "$work/sim/$module.framework" \
            -output "$work/$package/Native/$module.xcframework"
    }

    apple_provider openfood-off OpenFoodOffNative libopenfood_off_native.dylib
    apple_provider openfood-usda OpenFoodUsdaNative libopenfood_usda_native.dylib
fi

for package in "${packages[@]}"; do
    archive="$output/$package-swift-0.1.0.tar.gz"
    "${PYTHON:-python3}" scripts/package/create-tar-gz.py "$work" "$package" "$archive"
    printf '%s\n' "$archive"
done
