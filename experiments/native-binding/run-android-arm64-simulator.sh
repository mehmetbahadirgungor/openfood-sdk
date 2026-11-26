#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
android_sdk="$(printenv ANDROID_SDK_ROOT || printenv ANDROID_HOME || printf '%s/Library/Android/sdk' "$HOME")"
api="$(printenv ANDROID_API || printf '36')"
ndk_version="$(printenv ANDROID_NDK_VERSION || printf '28.2.13676358')"
android_ndk="$android_sdk/ndk/$ndk_version"
avd_name="openfood_poc_arm64_$$"
image="system-images;android-$api;google_apis;arm64-v8a"
work="$(mktemp -d)"
emulator_pid=
emulator_serial=
cleanup() {
  if [[ -n "$emulator_serial" ]]; then
    adb -s "$emulator_serial" emu kill >/dev/null 2>&1 || true
  fi
  if [[ -n "$emulator_pid" ]]; then
    wait "$emulator_pid" 2>/dev/null || true
  fi
  if command -v avdmanager >/dev/null 2>&1; then
    avdmanager delete avd -n "$avd_name" >/dev/null 2>&1 || true
  elif [[ -x "$android_sdk/cmdline-tools/latest/bin/avdmanager" ]]; then
    "$android_sdk/cmdline-tools/latest/bin/avdmanager" delete avd -n "$avd_name" >/dev/null 2>&1 || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT

if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
  echo 'This gate requires an ARM64 macOS host so the Android ARM64 emulator runs without ISA translation.' >&2
  exit 2
fi
export ANDROID_HOME="$android_sdk"
export ANDROID_SDK_ROOT="$android_sdk"
export PATH="$android_sdk/platform-tools:$android_sdk/emulator:$android_sdk/cmdline-tools/latest/bin:$PATH"

sdkmanager="$(command -v sdkmanager || true)"
if [[ -z "$sdkmanager" ]]; then
  echo 'Android command-line tools are missing from the Codemagic macOS image.' >&2
  exit 1
fi

set +o pipefail
yes | "$sdkmanager" --licenses --sdk_root="$android_sdk" >/dev/null
license_status="${PIPESTATUS[1]}"
set -o pipefail
if [[ "$license_status" != 0 ]]; then
  echo "Android SDK license setup failed with status $license_status." >&2
  exit "$license_status"
fi
"$sdkmanager" --sdk_root="$android_sdk" \
  "platform-tools" "platforms;android-$api" "emulator" \
  "ndk;$ndk_version" "$image"
avdmanager="$(command -v avdmanager || true)"
emulator="$(command -v emulator || true)"
if [[ -z "$avdmanager" || -z "$emulator" ]]; then
  echo 'Android emulator tools are missing after SDK package installation.' >&2
  exit 1
fi
if [[ ! -d "$android_ndk/toolchains/llvm/prebuilt/darwin-arm64" ]]; then
  echo "Android NDK $ndk_version for darwin-arm64 is missing at $android_ndk." >&2
  exit 1
fi
rustup target add aarch64-linux-android
printf 'no\n' | "$avdmanager" create avd --force -n "$avd_name" -k "$image"

"$emulator" -avd "$avd_name" -no-window -no-audio -no-boot-anim \
  -gpu swiftshader_indirect -wipe-data >"$work/emulator.log" 2>&1 &
emulator_pid=$!
for attempt in {1..90}; do
  emulator_serial="$(adb devices | awk '/^emulator-[0-9]+[[:space:]]+device$/ {print $1; exit}')"
  if [[ -n "$emulator_serial" ]]; then break; fi
  if ! kill -0 "$emulator_pid" 2>/dev/null; then break; fi
  sleep 2
done
if [[ -z "$emulator_serial" ]]; then
  echo 'Android ARM64 emulator did not register with adb.' >&2
  cat "$work/emulator.log" >&2
  exit 1
fi
booted=false
for attempt in {1..180}; do
  if [[ "$(adb -s "$emulator_serial" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; then
    booted=true
    break
  fi
  if ! kill -0 "$emulator_pid" 2>/dev/null; then break; fi
  sleep 2
done
if [[ "$booted" != true ]]; then
  echo 'Android ARM64 emulator failed to boot.' >&2
  cat "$work/emulator.log" >&2
  exit 1
fi
guest_abi="$(adb -s "$emulator_serial" shell getprop ro.product.cpu.abi | tr -d '\r')"
guest_arch="$(adb -s "$emulator_serial" shell uname -m | tr -d '\r')"
printf 'Host: %s %s; Android guest: %s (%s)\n' "$(uname -s)" "$(uname -m)" "$guest_arch" "$guest_abi"
[[ "$guest_abi" == arm64-v8a && "$guest_arch" == aarch64 ]]

binary="$work/openfood-native-android-arm64"
ndk_clang="$android_ndk/toolchains/llvm/prebuilt/darwin-arm64/bin/aarch64-linux-android24-clang"
[[ -x "$ndk_clang" ]]
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$ndk_clang"
POC_CRATE_TARGET=aarch64-linux-android \
  POC_CRATE_BINARY="$binary" \
  bash "$root/run-crates.sh"
file "$binary"
file "$binary" | grep -Eqi 'ARM aarch64|arm64|aarch64'
remote="/data/local/tmp/openfood-native-arm64"
adb -s "$emulator_serial" push "$binary" "$remote" >/dev/null
adb -s "$emulator_serial" shell chmod 755 "$remote"
output="$(adb -s "$emulator_serial" shell "$remote" 2>&1 | tr -d '\r')"
printf '%s\n' "$output"
grep -F 'PASS independent Cargo provider archives share one Rust client' <<<"$output"
