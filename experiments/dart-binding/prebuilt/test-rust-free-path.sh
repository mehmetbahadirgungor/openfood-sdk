#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/../../.." && pwd)"
source "$root/experiments/dart-binding/prebuilt/rust-free-path.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

rust_primary="$work/rust-primary/bin"
rust_secondary="$work/rust-secondary/bin"
rust_directory_link="$work/rust-directory-link"
mixed_tools="$work/mixed-tools/bin"
safe_tools="$work/safe-tools/bin"
mkdir -p "$rust_primary" "$rust_secondary" "$mixed_tools" "$safe_tools"
ln -s "$rust_secondary" "$rust_directory_link"

for tool in python3 grep rm mkdir chmod ln cat sleep; do
  system_tool="$(type -P "$tool")"
  ln -s "$system_tool" "$safe_tools/$tool"
done

make_fake_tool() {
  local path="$1"
  local output="$2"
  mkdir -p "$(dirname "$path")"
  cat >"$path" <<SCRIPT
#!/bin/sh
printf '%s\\n' '$output'
SCRIPT
  chmod +x "$path"
}

for tool in cargo rustc rustup rustfmt; do
  make_fake_tool "$rust_primary/$tool" "primary-$tool"
done
make_fake_tool "$rust_primary/cargo-expand" primary-cargo-expand
make_fake_tool "$rust_secondary/cargo" secondary-cargo
ln -s "$rust_primary/rustc" "$rust_secondary/rustc"
make_fake_tool "$rust_secondary/rustup" secondary-rustup
make_fake_tool "$rust_secondary/rustfmt" secondary-rustfmt

# This directory deliberately mixes Rust binaries with commands Flutter needs.
make_fake_tool "$mixed_tools/cargo" mixed-cargo
ln -s "$rust_secondary/rustc" "$mixed_tools/rustc"
make_fake_tool "$mixed_tools/rustup" mixed-rustup
make_fake_tool "$mixed_tools/cargo-expand" mixed-cargo-expand
make_fake_tool "$mixed_tools/rust-analyzer" mixed-rust-analyzer
make_fake_tool "$mixed_tools/flutter" flutter-from-mixed-tools
cat >"$mixed_tools/pod" <<'SH'
#!/bin/sh
printf '%s\n' "$0"
SH
chmod +x "$mixed_tools/pod"
make_fake_tool "$mixed_tools/ruby" ruby-from-mixed-tools
make_fake_tool "$mixed_tools/xcodebuild" xcodebuild-from-mixed-tools
make_fake_tool "$mixed_tools/xcrun" xcrun-from-mixed-tools

PATH="$rust_primary:$mixed_tools:$rust_secondary:$rust_directory_link:$rust_primary:$safe_tools"
export PATH
hash -p "$rust_primary/cargo" cargo
alias rustup='false'
cargo() { return 99; }
rustc() { return 99; }
rustup() { return 99; }

discovery_log="$work/discovery.log"
poc_apply_rust_free_path "$work/wrappers" >"$discovery_log"

for location in \
  "$rust_primary/cargo" \
  "$rust_secondary/cargo" \
  "$rust_directory_link/cargo" \
  "$mixed_tools/cargo" \
  "$mixed_tools/rustc"; do
  grep -F "$location -> " "$discovery_log" >/dev/null || {
    echo "Rust executable location was not audited: $location" >&2
    exit 1
  }
done
grep -F "Clearing cached Rust command: cargo -> $rust_primary/cargo" \
  "$discovery_log" >/dev/null

for tool in cargo rustc rustup rustfmt cargo-expand rust-analyzer; do
  if command -v "$tool" >/dev/null 2>&1 || type -P "$tool" >/dev/null 2>&1; then
    echo "Rust command is still reachable after sanitization: $tool" >&2
    exit 1
  fi
  if hash -t "$tool" >/dev/null 2>&1; then
    echo "Rust command remains cached after sanitization: $tool" >&2
    exit 1
  fi
  if declare -F "$tool" >/dev/null 2>&1; then
    echo "Rust shell function remains after sanitization: $tool" >&2
    exit 1
  fi
  if alias "$tool" >/dev/null 2>&1; then
    echo "Rust shell alias remains after sanitization: $tool" >&2
    exit 1
  fi
done

[[ "$(flutter --version)" == flutter-from-mixed-tools ]]
[[ "$(pod --version)" == "$mixed_tools/pod" ]]
[[ "$(ruby --version)" == ruby-from-mixed-tools ]]
[[ "$(xcodebuild -version)" == xcodebuild-from-mixed-tools ]]
[[ "$(xcrun --version)" == xcrun-from-mixed-tools ]]

echo 'PASS Rust-free PATH regression: duplicate installs, symlinks, command cache, Flutter, Xcode and CocoaPods.'
