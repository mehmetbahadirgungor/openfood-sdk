#!/usr/bin/env bash
set -euo pipefail

# Physical Android ARM64 release-candidate validation helper.
# Executes the verified staged Android consumer APKs (jvm-{core,off,usda,both})
# and installs the staged Flutter ARM64 release Pantry APK on a USB-connected
# physical arm64-v8a device, then records sanitized device/evidence provenance
# without leaking device serial numbers or secrets.

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
source scripts/package/new-output-directory.sh
source scripts/test/m12-tools.sh

if [[ $# -lt 2 || $# -gt 3 ]]; then
    printf 'Usage: %s <verified-android-stage-dir> <new-evidence-output-dir> [candidate-sha]\n' "$0" >&2
    exit 2
fi

stage_in=$(cd -- "$1" && pwd)
out_arg=$2
candidate=${3:-77a7600cec7d1f25d44202164699ccc48d418bbe}

: "${ANDROID_HOME:?Set ANDROID_HOME to the Android SDK directory}"
adb="$ANDROID_HOME/platform-tools/adb"
m12_require_commands "$adb" python3 sha256sum git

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

# Select target physical device and fail fast on emulators before stage verification.
if [[ -z ${ANDROID_SERIAL:-} ]]; then
    mapfile -t devices < <("$adb" devices | awk 'NR>1 && $2=="device" {print $1}')
    if [[ ${#devices[@]} != 1 ]]; then
        printf 'Expected exactly one connected ADB device (found %d); set ANDROID_SERIAL.\n' "${#devices[@]}" >&2
        exit 2
    fi
    ANDROID_SERIAL=${devices[0]}
fi
export ANDROID_SERIAL

if [[ $ANDROID_SERIAL == emulator-* ]]; then
    printf 'Refusing to record emulator (%s) as physical Android ARM64 hardware.\n' "$ANDROID_SERIAL" >&2
    exit 2
fi

qemu_prop=$("$adb" -s "$ANDROID_SERIAL" shell getprop ro.kernel.qemu | tr -d '\r')
hw_prop=$("$adb" -s "$ANDROID_SERIAL" shell getprop ro.hardware | tr -d '\r')
if [[ $qemu_prop == 1 || $hw_prop == ranchu || $hw_prop == goldfish ]]; then
    printf 'Refusing emulated Android device (ro.kernel.qemu=%s, ro.hardware=%s).\n' "$qemu_prop" "$hw_prop" >&2
    exit 2
fi

abi=$("$adb" -s "$ANDROID_SERIAL" shell getprop ro.product.cpu.abi | tr -d '\r')
if [[ $abi != arm64-v8a ]]; then
    printf 'Physical Android validation requires primary ABI arm64-v8a (found %s).\n' "$abi" >&2
    exit 2
fi

# Verify staged AARs, APKs, zipalign 16 KiB alignment, apksigner, and ELF LOAD alignment.
bash scripts/test/m12-android-stage.sh --verify "$stage_in"

model=$("$adb" -s "$ANDROID_SERIAL" shell getprop ro.product.model | tr -d '\r')
manufacturer=$("$adb" -s "$ANDROID_SERIAL" shell getprop ro.product.manufacturer | tr -d '\r')
android_release=$("$adb" -s "$ANDROID_SERIAL" shell getprop ro.build.version.release | tr -d '\r')
api_level=$("$adb" -s "$ANDROID_SERIAL" shell getprop ro.build.version.sdk | tr -d '\r')
page_size=$("$adb" -s "$ANDROID_SERIAL" shell getconf PAGE_SIZE | tr -d '\r')
kernel_release=$("$adb" -s "$ANDROID_SERIAL" shell uname -r | tr -d '\r')

openfood_new_output_directory "$out_arg"
out=$(cd -- "$out_arg" && pwd)
mkdir -p "$out/logs"

{
    printf 'manufacturer=%s\n' "$manufacturer"
    printf 'model=%s\n' "$model"
    printf 'android_release=%s\n' "$android_release"
    printf 'api_level=%s\n' "$api_level"
    printf 'primary_abi=%s\n' "$abi"
    printf 'page_size_bytes=%s\n' "$page_size"
    printf 'kernel=%s\n' "$kernel_release"
    printf 'serial_redacted=true\n'
} > "$out/device-profile.txt"

(
    cd -- "$stage_in"
    sha256sum aar/*.aar aar/*.pom consumers/*.apk
) > "$out/staged-artifacts.sha256"

# Run all 4 staged JVM Android consumer APKs on the physical ARM64 device.
for provider in core off usda both; do
    OPENFOOD_ANDROID_PROVIDERS="$provider" ANDROID_TEST_ABIS=arm64-v8a \
        bash scripts/test/jvm-android.sh --run-only "$stage_in/consumers/jvm-$provider.apk" \
        2>&1 | tee "$out/logs/jvm-$provider.txt"
done

# Install the staged Flutter ARM64 release Pantry APK.
pantry_apk="$stage_in/consumers/openfood-pantry-android-arm64.apk"
"$adb" -s "$ANDROID_SERIAL" install -r --abi arm64-v8a "$pantry_apk" 2>&1 | tee "$out/logs/pantry-install.txt"
"$adb" -s "$ANDROID_SERIAL" shell am start -W -n org.openfood.sdk.openfood_flutter_example/.MainActivity \
    2>&1 | tee "$out/logs/pantry-launch.txt"

printf '\n=== Manual Pantry Hardware Checks ===\n'
printf '1. Confirm Pantry cold launch succeeded on %s %s (Android %s, API %s, %s, page_size=%s).\n' \
    "$manufacturer" "$model" "$android_release" "$api_level" "$abi" "$page_size"
printf '2. Confirm local pantry search, item details, and nutrition summary render without crashes.\n'
printf '3. Force-stop and relaunch with Airplane Mode enabled to verify offline startup.\n'
printf '4. Capture final logcat summary (optional) and press Enter when complete, or Ctrl-C to abort sealing.\n'
if [[ ${OPENFOOD_PHYSICAL_NONINTERACTIVE:-0} != 1 ]]; then
    read -r -p "Enter 'PASS' once all 3 Pantry hardware checks succeeded: " verdict
else
    verdict=${OPENFOOD_ANDROID_PANTRY_VERDICT:-}
fi
if [[ $verdict != PASS ]]; then
    printf 'Physical Pantry verification not confirmed (%s); aborting evidence seal.\n' "$verdict" >&2
    exit 1
fi

cat > "$out/pantry-hardware-checklist.txt" <<TXT
device=$manufacturer $model
android_release=$android_release
api_level=$api_level
primary_abi=$abi
page_size_bytes=$page_size
pantry_apk_sha256=$(sha256sum "$pantry_apk" | awk '{print $1}')
cold_launch=PASS
pantry_search_and_detail=PASS
offline_relaunch=PASS
TXT

python3 scripts/test/m12-evidence.py record --stage "$out" --candidate "$candidate" --revision "$revision" \
    --channel "Maintainer physical Android ARM64 hardware" --target "android-physical-arm64" \
    --toolchain "Android $android_release (API $api_level)" \
    --toolchain "ABI $abi (page_size=$page_size)" \
    --toolchain "Device $manufacturer $model"
python3 scripts/test/m12-evidence.py verify --stage "$out" --candidate "$candidate" --revision "$revision" \
    --channel "Maintainer physical Android ARM64 hardware" --target "android-physical-arm64"
printf 'PASS physical Android ARM64 evidence sealed in %s\n' "$out"
