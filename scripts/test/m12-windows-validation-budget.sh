#!/usr/bin/env bash
set -euo pipefail

: "${M12_WINDOWS_STARTED:?Windows job start is required}" "${GITHUB_OUTPUT:?}"
[[ $M12_WINDOWS_STARTED =~ ^[0-9]+$ ]]
now=$(date +%s)
# Stop the consumer step by minute 78, leaving twelve minutes for verification,
# upload, and runner cleanup within the 90-minute job.
remaining=$(( (M12_WINDOWS_STARTED + 78 * 60 - now) / 60 ))
if (( remaining < 1 || remaining > 78 )); then
    printf '%s\n' 'Windows setup exhausted the time available for native validation.' >&2
    exit 1
fi
printf 'minutes=%s\n' "$remaining" >> "$GITHUB_OUTPUT"
printf 'Windows consumer and benchmark step has %s minutes with 12 minutes reserved for finalization.\n' "$remaining"
