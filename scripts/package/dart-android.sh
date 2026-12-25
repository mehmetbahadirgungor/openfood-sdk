#!/usr/bin/env bash
set -euo pipefail

# Build the Android libraries for the Dart packages and stage them by package and platform.
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
if [[ $# != 2 || ! -x "$1/aarch64-linux-android24-clang" || ! -x "$1/x86_64-linux-android24-clang" ||
    ! -x "$1/llvm-readelf" ]]; then
    printf 'Usage: %s <NDK LLVM bin directory> <natives directory>\n' "$0" >&2
    exit 2
fi

ndk_tools=$(cd -- "$1" && pwd)
mkdir -p "$2"
output=$(cd -- "$2" && pwd)
source scripts/package/remap-rustflags.sh
openfood_append_rustflags -C link-arg=-Wl,-z,nodelete
target=${CARGO_TARGET_DIR:-target}

for platform in 'android_arm64 aarch64 AArch64' 'android_x64 x86_64 X86-64'; do
    read -r directory arch machine <<< "$platform"
    triple="$arch-linux-android"
    linker="$ndk_tools/${triple}24-clang"
    env "CARGO_TARGET_$(tr 'a-z-' 'A-Z_' <<< "$triple")_LINKER=$linker" \
        "CC_${triple//-/_}=$linker" "AR_${triple//-/_}=$ndk_tools/llvm-ar" \
        cargo build --locked --release --target "$triple" \
            -p openfood-dart-bridge -p openfood-off-native -p openfood-usda-native
    for library in 'openfood dart_bridge' 'openfood_off off_native' 'openfood_usda usda_native'; do
        read -r package suffix <<< "$library"
        name="libopenfood_$suffix.so"
        lib="$output/$package/$directory/$name"
        mkdir -p "${lib%/*}"
        "$ndk_tools/llvm-strip" --strip-unneeded -o "$lib" "$target/$triple/release/$name"
        "$ndk_tools/llvm-readelf" --file-header "$lib" | awk -v machine="$machine" \
            '/Type:.*DYN/ { shared = 1 } /Machine:/ && index($0, machine) { arch = 1 } END { exit !(shared && arch) }'
        alignments=$("$ndk_tools/llvm-readelf" -lW "$lib" | awk '$1 == "LOAD" { print $NF }')
        while IFS= read -r alignment; do
            if [[ -z $alignment ]] || (( alignment < 16384 )); then
                printf 'Unsupported ELF alignment in %s\n' "$lib" >&2
                exit 1
            fi
        done <<< "$alignments"
        if ! "$ndk_tools/llvm-readelf" -d "$lib" | grep -Eq '\(FLAGS_1\).*NODELETE'; then
            printf 'Missing DF_1_NODELETE in %s\n' "$lib" >&2
            exit 1
        fi
    done
done
printf '%s\n' 'PASS Android ARM64 and x64 Dart core and provider libraries'
