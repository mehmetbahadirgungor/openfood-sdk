#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/package/native-platform.sh

rustc() {
    [[ "$*" == '--print host-tuple' ]]
    case "$host" in
        *-pc-windows-msvc) printf '%s\r\n' "$host" ;;
        *) printf '%s\n' "$host" ;;
    esac
}
cygpath() {
    [[ "$*" == '-am -- /c/native/fixture' ]]
    printf '%s\n' 'C:/native/fixture'
}

while read -r host rid abi jna library executable; do
    openfood_native_platform
    [[ "$native_rid" == "$rid" && "$dart_abi" == "$abi" && "$jna_resource" == "$jna" ]]
    [[ "${lib_prefix}fixture.$lib_suffix" == "$library" && "fixture$exe_suffix" == "$executable" ]]
    if [[ $native_os == win ]]; then
        [[ $(openfood_native_path /c/native/fixture) == C:/native/fixture ]]
    fi
done <<'HOSTS'
x86_64-unknown-linux-gnu linux-x64 linux_x64 linux-x86-64 libfixture.so fixture
aarch64-unknown-linux-gnu linux-arm64 linux_arm64 linux-aarch64 libfixture.so fixture
x86_64-pc-windows-msvc win-x64 windows_x64 win32-x86-64 fixture.dll fixture.exe
aarch64-pc-windows-msvc win-arm64 windows_arm64 win32-aarch64 fixture.dll fixture.exe
x86_64-apple-darwin osx-x64 macos_x64 darwin-x86-64 libfixture.dylib fixture
aarch64-apple-darwin osx-arm64 macos_arm64 darwin-aarch64 libfixture.dylib fixture
HOSTS

host=x86_64-unknown-linux-musl
if openfood_native_platform 2>/dev/null; then
    printf '%s\n' 'Unexpected device-less validation for an unsupported Rust host.' >&2
    exit 1
fi
(
    unset CARGO_ENCODED_RUSTFLAGS CARGO_LLVM_COV
    RUSTFLAGS='--cfg m12_fixture'
    CARGO_HOME='/c/validation tools/cargo'
    MSYS2_ENV_CONV_EXCL=EXISTING_FLAG
    uname() { printf '%s\n' MINGW64_NT; }
    rustc() { [[ $* == '--print sysroot' ]] && printf '%s\n' 'C:\validation tools\rust'; }
    cygpath() {
        case "$1:$3" in
            '-am:/c/validation tools/cargo') printf '%s\n' 'C:/validation tools/cargo' ;;
            '-aw:/c/validation tools/cargo') printf '%s\n' 'C:\validation tools\cargo' ;;
            *) printf '%s\n' "$3" ;;
        esac
    }
    source scripts/package/remap-rustflags.sh
    separator=$'\x1f'
    [[ "$CARGO_ENCODED_RUSTFLAGS$separator" == *"$separator--remap-path-prefix=C:/validation tools/cargo=/cargo$separator"* ]]
    [[ "$CARGO_ENCODED_RUSTFLAGS$separator" == *"$separator--remap-path-prefix=C:\validation tools\cargo=/cargo$separator"* ]]
    [[ "$CARGO_ENCODED_RUSTFLAGS" == "--cfg${separator}m12_fixture$separator"* ]]
    [[ $MSYS2_ENV_CONV_EXCL == 'EXISTING_FLAG;CARGO_ENCODED_RUSTFLAGS' ]]
)
printf '%s\n' 'Native package platform mappings passed.'
