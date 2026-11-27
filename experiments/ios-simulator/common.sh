#!/usr/bin/env bash

POC_IOS_SIMULATOR_HELPER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
POC_IOS_SIMULATOR_UDID="${POC_IOS_SIMULATOR_UDID:-}"
POC_IOS_SIMULATOR_CREATED=false

poc_ios_simulator_select() {
  local selection
  selection="$(python3 "$POC_IOS_SIMULATOR_HELPER_DIR/discover.py")"
  IFS=$'\t' read -r POC_IOS_SIMULATOR_UDID POC_IOS_SIMULATOR_CREATED <<<"$selection"
  if [[ -z "$POC_IOS_SIMULATOR_UDID" ]]; then
    echo "simctl did not return an iOS simulator UDID: $selection" >&2
    return 1
  fi
  export POC_IOS_SIMULATOR_UDID
}

poc_ios_simulator_boot() {
  local state
  state="$(python3 "$POC_IOS_SIMULATOR_HELPER_DIR/discover.py" --state "$POC_IOS_SIMULATOR_UDID")"
  if [[ "$state" != "Booted" && "$state" != "Booting" ]]; then
    xcrun simctl boot "$POC_IOS_SIMULATOR_UDID"
  fi
  xcrun simctl bootstatus "$POC_IOS_SIMULATOR_UDID" -b
}

poc_ios_simulator_cleanup() {
  [[ -n "$POC_IOS_SIMULATOR_UDID" ]] || return 0
  xcrun simctl shutdown "$POC_IOS_SIMULATOR_UDID" 2>/dev/null || true
  if [[ "$POC_IOS_SIMULATOR_CREATED" == "true" ]]; then
    xcrun simctl delete "$POC_IOS_SIMULATOR_UDID" 2>/dev/null || true
  fi
}
