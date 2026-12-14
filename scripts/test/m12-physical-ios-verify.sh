#!/usr/bin/env bash
set -euo pipefail

# Physical iPhone (iOS ARM64) release-candidate verification & provenance sealing helper.
# Run on a maintainer macOS host after signing and deploying the staged Flutter iOS
# Release Pantry app (Runner.app) to a physical iPhone via Xcode. Records sanitized
# binary/signing/device verification without storing UDIDs, signing certificates, or secrets.

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
source scripts/package/new-output-directory.sh
source scripts/test/m12-tools.sh

if [[ $# -lt 2 || $# -gt 3 ]]; then
    printf 'Usage: %s <signed-Runner.app-path> <new-evidence-output-dir> [candidate-sha]\n' "$0" >&2
    exit 2
fi

if [[ $(uname -s) != Darwin ]]; then
    printf 'This physical iOS verification helper must run on macOS.\n' >&2
    exit 2
fi

app_path=$(cd -- "$1" && pwd)
out_arg=$2
candidate=${3:-77a7600cec7d1f25d44202164699ccc48d418bbe}

m12_require_commands git python3 codesign xcrun xcodebuild shasum

revision=$(git rev-parse HEAD)
test -z "$(git status --porcelain)"
if [[ $(git rev-parse --is-shallow-repository) == true ]]; then
    printf '%s\n' 'Full git history required for candidate ancestry verification.' >&2
    exit 2
fi
git merge-base --is-ancestor "$candidate" "$revision"
if ! git diff --quiet "$candidate" HEAD -- Cargo.toml Cargo.lock rust-toolchain.toml \
    LICENSE-MIT LICENSE-APACHE THIRD_PARTY_NOTICES.txt crates bindings \
    packages ':(exclude,glob)packages/**/tests/**'; then
    printf '%s\n' 'Production candidate sources differ from accepted candidate.' >&2
    exit 1
fi

runner_bin="$app_path/Runner"
bridge_framework="$app_path/Frameworks/OpenFoodDartBridge.framework/OpenFoodDartBridge"
bridge_dylib="$app_path/Frameworks/libopenfood_dart_bridge.dylib"
test -f "$runner_bin"

# Verify code signature integrity without recording private signing identity strings.
codesign --verify --deep --strict "$app_path"

# Verify arm64 iOS device slices (not simulator).
runner_archs=$(xcrun lipo -archs "$runner_bin")
[[ $runner_archs == *arm64* ]]
runner_build=$(xcrun vtool -show-build "$runner_bin")
grep -Fq 'platform IOS' <<< "$runner_build"

bridge_bin=''
bridge_mode=''
bridge_sha256=''
bridge_build=''
if [[ -f $bridge_framework ]]; then
    bridge_bin=$bridge_framework
    bridge_mode='dynamic-framework'
elif [[ -f $bridge_dylib ]]; then
    bridge_bin=$bridge_dylib
    bridge_mode='dynamic-dylib'
else
    # scripts/test/m12-flutter-ios.sh device links libopenfood_dart_bridge.a statically into Runner
    # via -force_load and -Wl,-export_dynamic; verify exported FRB / OpenFood symbols directly.
    runner_syms=$(xcrun nm -gU "$runner_bin")
    if ! grep -Eq '(frbgen_openfood|openfood_dart_bridge|wire__crate__)' <<< "$runner_syms"; then
        printf 'Expected statically linked OpenFood Dart bridge symbols in %s or dynamic bridge in Frameworks.\n' "$runner_bin" >&2
        exit 1
    fi
    bridge_mode='static-linked-in-runner'
    bridge_archs=$runner_archs
    bridge_build=$runner_build
    bridge_sha256=$(shasum -a 256 "$runner_bin" | awk '{print $1}')
fi
if [[ -n $bridge_bin ]]; then
    bridge_archs=$(xcrun lipo -archs "$bridge_bin")
    [[ $bridge_archs == arm64 ]]
    bridge_build=$(xcrun vtool -show-build "$bridge_bin")
    grep -Fq 'platform IOS' <<< "$bridge_build"
    bridge_sha256=$(shasum -a 256 "$bridge_bin" | awk '{print $1}')
fi

device_model=${OPENFOOD_IOS_DEVICE_MODEL:-}
ios_version=${OPENFOOD_IOS_VERSION:-}
if [[ -z $device_model ]]; then
    read -r -p 'Sanitized iPhone model (e.g., iPhone 15 Pro): ' device_model
fi
if [[ -z $ios_version ]]; then
    read -r -p 'Physical iOS version (e.g., 18.5 or 26.5): ' ios_version
fi
if [[ ${OPENFOOD_PHYSICAL_NONINTERACTIVE:-0} != 1 ]]; then
    printf '\nConfirm on %s (iOS %s):\n' "$device_model" "$ios_version"
    printf '1. Signed Release Runner.app installed and cold-launched cleanly.\n'
    printf '2. Local Pantry search, item details, and nutrition summary succeeded.\n'
    printf '3. Force-quit and relaunch in Airplane Mode succeeded.\n'
    printf '4. Physical iOS Safari browser staging check completed (or mark PENDING if deferred).\n'
    read -r -p "Enter 'PASS' once Pantry hardware checks 1-3 succeeded: " pantry_verdict
    read -r -p "Enter iOS Safari staging status ('PASS' or 'PENDING'): " safari_verdict
else
    pantry_verdict=${OPENFOOD_IOS_PANTRY_VERDICT:-}
    safari_verdict=${OPENFOOD_IOS_SAFARI_VERDICT:-PENDING}
fi

if [[ $pantry_verdict != PASS ]]; then
    printf 'Physical iPhone Pantry check not confirmed (%s); aborting seal.\n' "$pantry_verdict" >&2
    exit 1
fi

case "$safari_verdict" in
    PASS|PENDING) ;;
    *) printf 'Invalid iOS Safari verdict: %s (expected PASS or PENDING)\n' "$safari_verdict" >&2; exit 2 ;;
esac

openfood_new_output_directory "$out_arg"
out=$(cd -- "$out_arg" && pwd)
xcode_ver=$(xcodebuild -version | sed -n '1p')

cat > "$out/device-and-binary-report.txt" <<TXT
device_model=$device_model
ios_version=$ios_version
xcode=$xcode_ver
runner_archs=$runner_archs
bridge_linkage=$bridge_mode
bridge_binary=${bridge_bin:+${bridge_bin#"$app_path"/}}
bridge_archs=$bridge_archs
codesign_deep_strict=PASS
runner_sha256=$(shasum -a 256 "$runner_bin" | awk '{print $1}')
bridge_sha256=$bridge_sha256
pantry_cold_launch=$pantry_verdict
pantry_search_and_detail=$pantry_verdict
pantry_offline_relaunch=$pantry_verdict
ios_safari_staging=$safari_verdict
udid_and_signing_identity_redacted=true
TXT

printf '%s\n' "$runner_build" > "$out/runner-vtool.txt"
printf '%s\n' "$bridge_build" > "$out/bridge-vtool.txt"

python3 scripts/test/m12-evidence.py record --stage "$out" --candidate "$candidate" --revision "$revision" \
    --channel "Maintainer physical iPhone hardware" --target "ios-physical-arm64" \
    --toolchain "$xcode_ver" \
    --toolchain "iOS $ios_version ($device_model)" \
    --toolchain "iOS Safari staging: $safari_verdict"
python3 scripts/test/m12-evidence.py verify --stage "$out" --candidate "$candidate" --revision "$revision" \
    --channel "Maintainer physical iPhone hardware" --target "ios-physical-arm64"
printf 'PASS physical iPhone ARM64 evidence sealed in %s\n' "$out"
