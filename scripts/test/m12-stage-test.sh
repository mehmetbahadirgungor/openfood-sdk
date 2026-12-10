#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/package/new-output-directory.sh
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

openfood_new_output_directory "$work/missing/parent/stage"
test -d "$work/missing/parent/stage"
openfood_new_output_directory "$work/missing/parent/second"
test -d "$work/missing/parent/second"
printf 'preserve me\n' > "$work/missing/parent/stage/previous.log"
if openfood_new_output_directory "$work/missing/parent/stage" 2>/dev/null; then
    printf '%s\n' 'An existing stage was accepted.' >&2
    exit 1
fi
grep -Fxq 'preserve me' "$work/missing/parent/stage/previous.log"

mkdir "$work/bin"
cat > "$work/bin/rustc" <<'SH'
#!/bin/sh
test "$*" = '--print host-tuple' || exit 1
printf '%s\n' 'x86_64-unknown-linux-gnu'
SH
cat > "$work/bin/node" <<'SH'
#!/bin/sh
printf '%s\n' 'Reached the native runtime check' >&2
exit 1
SH
chmod +x "$work/bin/rustc" "$work/bin/node"
stage="$work/nested parent/spaced stage"
candidate=$(git rev-parse HEAD)
if PATH="$work/bin:$PATH" bash scripts/test/m12-native.sh "$stage" "$candidate" > "$work/native.log" 2>&1; then
    printf '%s\n' 'The runtime check should stop the staging regression test.' >&2
    exit 1
fi
test -d "$stage/logs"
test -d "$stage/packages"
grep -Fxq 'Reached the native runtime check' "$work/native.log"
if PATH="$work/bin:$PATH" bash scripts/test/m12-native.sh "$stage" "$candidate" > "$work/native.log" 2>&1; then
    printf '%s\n' 'Native validation accepted an existing stage.' >&2
    exit 1
fi
if grep -Fxq 'Reached the native runtime check' "$work/native.log"; then
    printf '%s\n' 'Native validation continued past an existing stage.' >&2
    exit 1
fi
printf '%s\n' 'M12 stage creation checks passed.'
