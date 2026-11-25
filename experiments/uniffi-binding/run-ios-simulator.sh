#!/usr/bin/env bash
set -euo pipefail
if [[ $# -ne 3 || "$(uname -s)" != Darwin ]]; then
  echo "Usage on macOS: bash run-ios-simulator.sh GENERATED_DIR RUST_STATIC_LIB CONSUMER_SOURCE" >&2
  exit 2
fi
generated="$1"
library="$2"
consumer="$3"
work="$(mktemp -d)"
simulator=""
cleanup() {
  if [[ -n "$simulator" ]]; then
    xcrun simctl shutdown "$simulator" || true
    xcrun simctl delete "$simulator"
  fi
  rm -rf "$work"
}
trap cleanup EXIT
runtime="$(xcrun simctl list runtimes available -j | /usr/bin/python3 -c '
import json, sys
runtimes = json.load(sys.stdin)["runtimes"]
print(next(r["identifier"] for r in runtimes if "SimRuntime.iOS" in r["identifier"]))')"
simulator="$(xcrun simctl create OpenFoodBindingPoC com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$runtime")"
xcrun simctl boot "$simulator"
app="$work/OpenFoodBindingPoC.app"
mkdir "$app"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
map="$generated/openfood_poc_uniffiFFI.modulemap"
swift=(xcrun swiftc -sdk "$sdk" -target "$(uname -m)-apple-ios16.0-simulator" -parse-as-library
       -I "$generated" -Xcc "-fmodule-map-file=$map")
"${swift[@]}" -swift-version 5 -emit-object -emit-module -module-name OpenFoodPocBinding \
  -emit-module-path "$generated/OpenFoodPocBinding.swiftmodule" \
  "$generated/openfood_poc_uniffi.swift" -o "$work/Binding.o"
"${swift[@]}" -swift-version 6 "$consumer" "$work/Binding.o" "$library" \
  -o "$app/OpenFoodBindingPoC"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
<key>CFBundleIdentifier</key><string>org.openfood.bindingpoc</string>
<key>CFBundleExecutable</key><string>OpenFoodBindingPoC</string>
<key>CFBundleName</key><string>OpenFoodBindingPoC</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>MinimumOSVersion</key><string>16.0</string>
<key>UIDeviceFamily</key><array><integer>1</integer></array>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
xcrun simctl bootstatus "$simulator" -b
xcrun simctl install "$simulator" "$app"
xcrun simctl launch --console "$simulator" org.openfood.bindingpoc | tee "$work/console.log"
grep -F 'PASS Swift UniFFI async callbacks, typed errors and instance isolation' "$work/console.log"
grep -F 'PASS Swift callback replacement and release after in-flight operation' "$work/console.log"
