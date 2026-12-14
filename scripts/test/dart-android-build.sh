#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
if [[ $# != 1 || ! -x "$1/aarch64-linux-android24-clang" || ! -x "$1/llvm-readelf" ]]; then
    printf '%s\n' 'Pass the Android NDK LLVM bin directory containing the API 24 ARM64 linker.' >&2
    exit 2
fi

ndk_tools=$(cd -- "$1" && pwd)
(
    source scripts/package/remap-rustflags.sh
    openfood_append_rustflags -C link-arg=-Wl,-z,nodelete
    CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$ndk_tools/aarch64-linux-android24-clang" \
    CC_aarch64_linux_android="$ndk_tools/aarch64-linux-android24-clang" \
    AR_aarch64_linux_android="$ndk_tools/llvm-ar" \
        cargo build --locked --release --target aarch64-linux-android \
            -p openfood-dart-bridge -p openfood-off-native -p openfood-usda-native
)

target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)/aarch64-linux-android/release
for stem in openfood_dart_bridge openfood_off_native openfood_usda_native; do
    lib="$target/lib$stem.so"
    "$ndk_tools/llvm-readelf" --file-header "$lib" |
        awk '/Type:.*DYN/ { shared = 1 } /Machine:.*AArch64/ { arm64 = 1 } END { exit !(shared && arm64) }'
    alignments=$("$ndk_tools/llvm-readelf" -lW "$lib" | awk '$1 == "LOAD" { print $NF }')
    while IFS= read -r alignment; do
        if [[ -z $alignment ]] || (( alignment < 16384 )); then
            printf 'Unsupported ELF alignment in %s\n' "$lib" >&2
            exit 1
        fi
    done <<< "$alignments"
    dynamic=$("$ndk_tools/llvm-readelf" -d "$lib")
    if ! grep -Eq '\(FLAGS_1\).*NODELETE' <<< "$dynamic"; then
        printf 'Missing DF_1_NODELETE in %s\n' "$lib" >&2
        exit 1
    fi
done
printf '%s\n' 'PASS Android ARM64 Dart core and independent provider libraries'
