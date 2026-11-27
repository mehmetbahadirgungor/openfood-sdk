#!/usr/bin/env bash
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
failures=0

run_gate() {
  name="$1"
  shift
  printf '\n=== %s ===\n' "$name"
  if "$@"; then
    printf 'PASS GATE: %s\n' "$name"
  else
    status=$?
    printf 'FAIL GATE: %s (exit %s)\n' "$name" "$status" >&2
    failures=$((failures + 1))
  fi
}

run_gate 'Flutter iOS simulator with source-built Rust' \
  bash "$root/experiments/dart-binding/run-ios-simulator.sh"
run_gate 'Prebuilt Flutter iOS package without Rust tooling' \
  bash "$root/experiments/dart-binding/run-ios-prebuilt-simulator.sh"
run_gate 'Standalone Rust iOS simulator' \
  bash "$root/experiments/native-binding/run-ios-simulator.sh"
run_gate 'Dart macOS x64 prebuilt package under Rosetta' \
  bash "$root/experiments/dart-binding/prebuilt/run-macos-x64.sh"
android_gate_skipped=false
if [[ "${POC_SKIP_ANDROID_ARM64:-0}" == "1" ]]; then
  android_gate_skipped=true
  printf '\n=== Standalone Rust Android ARM64 emulator ===\n'
  echo 'SKIP GATE: Codemagic macOS M2 cannot run Android emulators; acceptance remains pending.'
else
  run_gate 'Standalone Rust Android ARM64 emulator' \
    bash "$root/experiments/native-binding/run-android-arm64-simulator.sh"
fi

if [[ "$failures" -ne 0 ]]; then
  printf 'POC-007 Codemagic run completed with %s failed gate(s).\n' "$failures" >&2
  exit 1
fi
if [[ "$android_gate_skipped" == true ]]; then
  echo 'INCOMPLETE: the four macOS M2 gates completed; standalone Rust Android ARM64 remains pending.'
else
  echo 'PASS all five POC-007 Codemagic gates.'
fi
