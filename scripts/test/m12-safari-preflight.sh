#!/usr/bin/env bash
set -euo pipefail

# Lightweight genuine Safari WebDriver preflight and environment diagnostics.
# Runs before expensive JS/Dart WASM compilation so GUI/Aqua or Remote Automation
# blocks fail fast with bounded diagnostic logs instead of wasting build minutes.

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
if [[ $(uname -s) != Darwin ]]; then
    printf '%s\n' 'scripts/test/m12-safari-preflight.sh requires macOS.' >&2
    exit 2
fi

diag_dir=${1:-${OPENFOOD_SAFARI_DIAGNOSTICS_DIR:-}}
if [[ -n $diag_dir ]]; then
    mkdir -p "$diag_dir"
    diag_dir=$(cd -- "$diag_dir" && pwd)
    export OPENFOOD_SAFARI_DIAGNOSTICS_DIR="$diag_dir"
fi

driver=${SAFARIDRIVER:-/usr/bin/safaridriver}
host_python=${HOST_PYTHON:-python3}
plist_buddy=${PLIST_BUDDY:-/usr/libexec/PlistBuddy}

snapshot_env() {
    local label=$1
    printf '=== Safari environment snapshot (%s) ===\n' "$label"
    printf 'user=%s\n' "$(id -un 2>/dev/null || printf unknown)"
    printf 'console_user=%s\n' "$(stat -f '%Su' /dev/console 2>/dev/null || printf unknown)"
    printf 'launchctl_manager=%s\n' "$(launchctl managername 2>/dev/null || printf unknown)"
    sw_vers 2>/dev/null || true
    if [[ -x $plist_buddy && -f /Applications/Safari.app/Contents/Info.plist ]]; then
        printf 'safari_version=%s (%s)\n' \
            "$("$plist_buddy" -c 'Print :CFBundleShortVersionString' /Applications/Safari.app/Contents/Info.plist 2>/dev/null || printf unknown)" \
            "$("$plist_buddy" -c 'Print :CFBundleVersion' /Applications/Safari.app/Contents/Info.plist 2>/dev/null || printf unknown)"
    fi
    "$driver" --version 2>&1 || true
    printf 'active_gui_processes:\n'
    ps -axo pid,user,comm 2>/dev/null | grep -E '(WindowServer|Safari|safaridriver|WebKit|loginwindow)' || true
}

record_snapshot() {
    local label=$1
    if [[ -n $diag_dir ]]; then
        snapshot_env "$label" | tee -a "$diag_dir/safari-preflight.log"
    else
        snapshot_env "$label"
    fi
}

record_snapshot before

if [[ ${OPENFOOD_SAFARI_SKIP_CLEANUP:-0} != 1 ]]; then
    pkill -x safaridriver 2>/dev/null || true
fi

if [[ ${OPENFOOD_SAFARI_SKIP_ENABLE:-0} != 1 ]]; then
    enable_rc=0
    if [[ -n $diag_dir ]]; then
        sudo -n "$driver" --enable 2>&1 | tee -a "$diag_dir/safari-preflight.log" || enable_rc=$?
    else
        sudo -n "$driver" --enable || enable_rc=$?
    fi
    if [[ $enable_rc -ne 0 ]]; then
        printf '%s\n' 'Failed to enable Safari Remote Automation via sudo -n safaridriver --enable.' >&2
        record_snapshot enable-failed >&2
        exit 1
    fi
fi

# Best-effort non-fatal first-run UI preferences; modern macOS sandboxes Safari
# container plists, so Remote Automation remains governed by safaridriver --enable.
if command -v defaults >/dev/null 2>&1; then
    defaults write com.apple.Safari IncludeDevelopMenu -bool true 2>/dev/null || true
    defaults write com.apple.Safari AutoFillFromAddressBook -bool false 2>/dev/null || true
    defaults write com.apple.Safari AutoFillPasswords -bool false 2>/dev/null || true
    defaults write com.apple.Safari SuppressSearchEngineSuggestionsNotification -bool true 2>/dev/null || true
fi

status=0
if [[ -n $diag_dir ]]; then
    "$host_python" "$root/tests/integration/dart-packages/browser.py" --preflight "$driver" \
        2>&1 | tee -a "$diag_dir/safari-preflight.log" || status=$?
else
    "$host_python" "$root/tests/integration/dart-packages/browser.py" --preflight "$driver" || status=$?
fi

if [[ $status -ne 0 ]]; then
    record_snapshot after-failure >&2
    printf '%s\n' 'Safari WebDriver preflight failed before SDK compilation. Inspect safari-preflight.log and safari-webdriver-failure.txt (or debug interactively via Codemagic SSH/VNC or a supervised local Mac).' >&2
    exit "$status"
fi
