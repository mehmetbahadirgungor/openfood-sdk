#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
simulator=
cleanup() {
  if [[ -n "$simulator" ]]; then
    xcrun simctl shutdown "$simulator" 2>/dev/null || true
    xcrun simctl delete "$simulator" 2>/dev/null || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT
case "$(uname -m)" in
  arm64) target=aarch64-apple-ios-sim ;;
  x86_64) target=x86_64-apple-ios ;;
  *) echo "Unsupported iOS simulator host" >&2; exit 2 ;;
esac
rustup target add "$target"
app="$work/OpenFoodRustPoc.app"
mkdir "$app"
SDKROOT="$(xcrun --sdk iphonesimulator --show-sdk-path)" \
  POC_CRATE_TARGET="$target" POC_CRATE_BINARY="$app/OpenFoodRustPoc" \
  bash "$root/run-crates.sh"
cat >"$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>org.openfood.rustpoc</string>
  <key>CFBundleExecutable</key><string>OpenFoodRustPoc</string>
  <key>CFBundleName</key><string>OpenFoodRustPoc</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>MinimumOSVersion</key><string>16.0</string>
  <key>UIDeviceFamily</key><array><integer>1</integer></array>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
runtime="$(xcrun simctl list runtimes available -j | /usr/bin/python3 -c '
import json, sys
runtimes = json.load(sys.stdin)["runtimes"]
print(next(r["identifier"] for r in runtimes if "SimRuntime.iOS" in r["identifier"]))')"
simulator="$(xcrun simctl create OpenFoodRustPoc com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$runtime")"
xcrun simctl boot "$simulator"
xcrun simctl bootstatus "$simulator" -b
xcrun simctl install "$simulator" "$app"
xcrun simctl launch --console "$simulator" org.openfood.rustpoc | tee "$work/console.log"
grep -F 'PASS independent Cargo provider archives share one Rust client' "$work/console.log"
