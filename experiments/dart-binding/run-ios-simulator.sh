#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
source "$root/../ios-simulator/common.sh"
if [[ "$(uname -s)" != Darwin ]]; then
  echo 'The Flutter iOS simulator fixture requires macOS and Xcode.' >&2
  exit 2
fi
work="$(mktemp -d)"
simulator="${POC_IOS_SIMULATOR_UDID:-}"
application=
cleanup() {
  if [[ -n "$simulator" ]]; then
    if [[ -n "$application" ]]; then
      xcrun simctl terminate "$simulator" "$application" 2>/dev/null || true
    fi
    poc_ios_simulator_cleanup
  fi
  rm -rf "$work"
}
trap cleanup EXIT
poc_ios_simulator_select
simulator="$POC_IOS_SIMULATOR_UDID"
export TMPDIR="$work"
POC_BOOTSTRAP_ONLY=1 bash "$root/run.sh" | tee "$work/bootstrap.log"
app="$(sed -n 's/^Experiment directory: //p' "$work/bootstrap.log")/openfood_binding_poc"
POC_SKIP_LINUX_BUILD=1 bash "$root/run-packages.sh" "$app"
cd "$app"
/usr/bin/python3 - <<'PYTHON'
from pathlib import Path

entry = Path("lib/poc_packages.dart")
source = entry.read_text()
marker = "  debugPrint(result);"
if source.count(marker) != 1:
    raise SystemExit("Expected a single Flutter fixture result marker")
source = "import 'dart:io';\n" + source.replace(
    marker,
    "  await File('${Directory.systemTemp.path}/openfood-poc-result.txt').writeAsString(result);\n"
    + marker,
)
entry.write_text(source)
PYTHON
flutter build ios --simulator --debug --no-pub -t lib/poc_packages.dart
bundle="$app/build/ios/iphonesimulator/Runner.app"
application="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$bundle/Info.plist")"
poc_ios_simulator_boot
xcrun simctl install "$simulator" "$bundle"
container="$(xcrun simctl get_app_container "$simulator" "$application" data)"
result_file="$container/tmp/openfood-poc-result.txt"
xcrun simctl launch --console "$simulator" "$application" >"$work/console.log" 2>&1 &
launch=$!
for attempt in {1..60}; do
  if [[ -s "$result_file" ]]; then
    grep -F 'PASS POC-004A: separate Dart packages and retained callbacks' "$result_file"
    exit
  fi
  if grep -F 'PASS POC-004A: separate Dart packages and retained callbacks' "$work/console.log"; then
    exit 0
  fi
  if ! kill -0 "$launch" 2>/dev/null || grep -Fq 'FAIL POC-004A' "$work/console.log"; then
    break
  fi
  sleep 1
done
cat "$work/console.log" >&2
exit 1
