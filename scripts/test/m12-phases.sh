#!/usr/bin/env bash

m12_phase_event() {
    local name=$1 event=$2 elapsed=$3 status=$4 timestamp
    timestamp=$(date -u '+%Y-%m-%dT%H:%M:%SZ')
    printf '[M12] %s %s %s elapsed=%ss exit=%s\n' "$timestamp" "$name" "$event" "$elapsed" "$status" >&2
    if [[ -n ${M12_PHASE_TIMINGS:-} ]]; then
        printf '%s\t%s\t%s\t%s\t%s\n' "$name" "$event" "$timestamp" "$elapsed" "$status" >> "$M12_PHASE_TIMINGS"
    fi
}

m12_phase() (
    local name=$1 log=$2 started=$SECONDS
    shift 2
    m12_phase_event "$name" start 0 -
    trap 'status=$?; m12_phase_event "$name" finish "$((SECONDS - started))" "$status"; exit "$status"' EXIT
    if [[ -n $log ]]; then
        "$@" 2>&1 | tee "$log"
    else
        "$@"
    fi
)
