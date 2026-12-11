#!/usr/bin/env bash

m12_require_commands() {
    local tool missing=0
    for tool in "$@"; do
        if ! command -v -- "$tool" >/dev/null; then
            printf 'Missing M12 validation command: %s\n' "$tool" >&2
            missing=1
        fi
    done
    return "$missing"
}
