#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Android/Sdk}}"
ndk_version=28.2.13676358
export RUSTUP_TOOLCHAIN=1.96.0
marker='PASS independent Cargo provider archives share one Rust client'

require() {
  if ! "$@"; then
    printf 'Requirement failed: %s\n' "$*" >&2
    exit 1
  fi
}

require test "$(uname -sm)" = 'Linux x86_64'
# Select only a single authorized USB device. Ignore wireless and emulator transports.
unset ANDROID_SERIAL
require test "$(adb -d get-state)" = device
device() { adb -d shell "$@" | tr -d '\r'; }
require test "$(device uname -m)" = aarch64
require test "$(device getprop ro.product.cpu.abi)" = arm64-v8a
for property in ro.kernel.qemu ro.boot.qemu; do
  value="$(device getprop "$property")"
  require test "$value" != 1
done
api="$(device getprop ro.build.version.sdk)"
require test "$api" -ge 24
printf 'USB device: %s %s, Android %s (API %s), aarch64 / arm64-v8a\n' \
  "$(device getprop ro.product.manufacturer)" "$(device getprop ro.product.model)" \
  "$(device getprop ro.build.version.release)" "$api"
adb version
rustc --version
cargo --version
ndk="$sdk/ndk/$ndk_version/toolchains/llvm/prebuilt/linux-x86_64/bin"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$ndk/aarch64-linux-android24-clang"
require test -x "$CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER"
printf 'Android NDK %s, target API 24\n' "$ndk_version"
"$CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER" --version

work="$(mktemp -d)"
remote=''
cleanup() {
  local status=$?
  if [[ -n "$remote" ]]; then
    if ! adb -d shell "rm -f '$remote/probe' && rmdir '$remote'"; then
      printf 'Device cleanup failed for %s\n' "$remote" >&2
      status=1
    fi
  fi
  rm -rf "$work"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

binary="$work/probe"
POC_CRATE_TARGET=aarch64-linux-android POC_CRATE_BINARY="$binary" bash "$root/run-crates.sh"
elf="$("$ndk/llvm-readelf" -h -l -n "$binary")"
file "$binary"
require grep -Eq 'Class: +ELF64' <<<"$elf"
require grep -Eq 'Machine: +AArch64' <<<"$elf"
require grep -Fq '[Requesting program interpreter: /system/bin/linker64]' <<<"$elf"
require grep -Fq '.note.android.ident' <<<"$elf"
sha256sum "$binary"

candidate="/data/local/tmp/openfood-poc-${work##*.}"
adb -d shell "mkdir '$candidate'"
remote="$candidate"
# Avoid printing ADB transfer diagnostics that can contain device identifiers.
if ! adb -d push "$binary" "$remote/probe" >"$work/push.log" 2>&1; then
  echo 'ADB push failed.' >&2
  exit 1
fi
adb -d shell "chmod 700 '$remote/probe'"
status=0
adb -d shell -T "'$remote/probe'" >"$work/device.log" 2>&1 || status=$?
tr -d '\r' <"$work/device.log"
printf 'Device execution exit status: %s\n' "$status"
require test "$status" -eq 0
require grep -Fxq "$marker" <(tr -d '\r' <"$work/device.log")
adb -d shell "rm -f '$remote/probe' && rmdir '$remote' && test ! -e '$remote'"
remote=''
echo 'Verified device artifact cleanup.'
