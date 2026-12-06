#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
if [[ $# -lt 1 || $# -gt 2 ]]; then
    printf 'Usage: %s <base-revision> [head-revision]\n' "$0" >&2
    exit 2
fi
base=$(git rev-parse --verify --end-of-options "$1^{commit}")
head=$(git rev-parse --verify --end-of-options "${2:-HEAD}^{commit}")
if ! git merge-base --is-ancestor "$base" "$head"; then
    printf '%s\n' 'The base revision must be an ancestor of the head revision.' >&2
    exit 1
fi

printf '%s\n\n' '# OpenFood SDK changelog' '## v0.1.0 development'
printf '%s\n\n' 'Private MVP candidate. Release readiness is tracked in [IMPLEMENTATION_STATUS.md](IMPLEMENTATION_STATUS.md).'
git log --reverse --no-merges --format='- %s (`%h`)' "$base..$head"
