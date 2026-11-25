#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 || ! -f "$2" ]]; then
  echo "Usage: bash run-android-apk.sh DEVICE_SERIAL /absolute/path/to/app-release.apk" >&2
  exit 2
fi

adb=(adb -s "$1")
package="${ANDROID_PACKAGE:-com.example.openfood_binding_poc}"
tag="${ANDROID_LOG_TAG:-flutter}"
pass="${ANDROID_PASS_MARKER:-PASS POC-004A: separate Dart packages and retained callbacks}"
for i in {1..60}; do
  if [[ "$("${adb[@]}" shell getprop sys.boot_completed 2>/dev/null || true)" == 1 ]]; then
    break
  fi
  sleep 2
done
[[ "$("${adb[@]}" shell getprop sys.boot_completed)" == 1 ]]
"${adb[@]}" shell getprop ro.product.cpu.abi
"${adb[@]}" shell getprop ro.build.version.sdk
install_options=(-r)
if [[ -n "${ANDROID_ABI:-}" ]]; then
  install_options+=(--abi "$ANDROID_ABI")
fi
"${adb[@]}" install "${install_options[@]}" "$2"
if [[ -n "${ANDROID_ABI:-}" ]]; then
  package_info="$("${adb[@]}" shell dumpsys package "$package")"
  grep -F "primaryCpuAbi=$ANDROID_ABI" <<<"$package_info"
fi
"${adb[@]}" shell am force-stop "$package"
"${adb[@]}" shell am start -W -n "$package/.MainActivity"
for i in {1..20}; do
  pid="$("${adb[@]}" shell pidof -s "$package" || true)"
  if [[ -n "$pid" ]]; then
    logs="$("${adb[@]}" logcat -d --pid="$pid" -s "$tag:I" AndroidRuntime:E)"
    if grep -F "$pass" <<<"$logs"; then
      exit 0
    fi
    if grep -Eq 'FAIL POC-004A|FAIL UniFFI Android|FATAL EXCEPTION' <<<"$logs"; then
      printf '%s\n' "$logs" >&2
      exit 1
    fi
  fi
  sleep 1
done
echo "No acceptance result received from $package" >&2
exit 1
