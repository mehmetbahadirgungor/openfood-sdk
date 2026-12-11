#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export M12_PHASE_TIMINGS="$work/phase timings.tsv"

bash -euo pipefail -c 'source scripts/test/m12-phases.sh; m12_phase pass "$1" printf "%s\n" fixture' bash "$work/ok log"
grep -Fxq fixture "$work/ok log"
status=0
bash -euo pipefail -c '
    source scripts/test/m12-phases.sh
    fails() { printf "%s\n" "original error"; return 23; }
    m12_phase fail "$1" fails
    printf "%s\n" "unreachable after failed phase"
' bash "$work/failed log" > "$work/captured console" 2>&1 || status=$?
test "$status" -eq 23
grep -Fxq 'original error' "$work/failed log"
if grep -q 'unreachable' "$work/captured console"; then exit 1; fi
test "$(wc -l < "$M12_PHASE_TIMINGS")" -eq 4
grep -Eq '^pass[[:space:]]+finish[[:space:]].*[[:space:]]0$' "$M12_PHASE_TIMINGS"
grep -Eq '^fail[[:space:]]+finish[[:space:]].*[[:space:]]23$' "$M12_PHASE_TIMINGS"

mkdir -p "$work/source/native/logs" "$work/source/native/packages"
cp "$M12_PHASE_TIMINGS" "$work/source/native/phase-timings.tsv"
printf 'release payload\n' > "$work/source/native/packages/private.whl"
printf 'unlisted log\n' > "$work/source/native/logs/unlisted.txt"
python3 - "$work/source/native/logs/python.txt" <<'PY'
from pathlib import Path
import sys
Path(sys.argv[1]).write_bytes(b"X" * 100000 + b"\nERROR: last line\n")
PY
GITHUB_SHA=$(git rev-parse HEAD) SUITE=windows-jvm python3 scripts/test/m12-diagnostics.py "$work/source" "$work/failed diagnostics"
test "$(wc -c < "$work/failed diagnostics/python.txt")" -eq 65536
grep -Fxq 'ERROR: last line' "$work/failed diagnostics/python.txt"
test ! -e "$work/failed diagnostics/private.whl"
test ! -e "$work/failed diagnostics/unlisted.txt"
test ! -e "$work/failed diagnostics/M12-PROVENANCE.json"
grep -Fq 'failed-run diagnostics only' "$work/failed diagnostics/M12-DIAGNOSTICS.json"
(cd -- "$work/failed diagnostics" && sha256sum --strict --check M12-DIAGNOSTIC-SHA256SUMS)

now=$(date +%s)
M12_WINDOWS_STARTED=$((now - 8 * 60)) GITHUB_OUTPUT="$work/budget" bash scripts/test/m12-windows-validation-budget.sh
grep -Eq '^minutes=(69|70)$' "$work/budget"
if M12_WINDOWS_STARTED=$((now - 78 * 60)) GITHUB_OUTPUT="$work/invalid-budget" bash scripts/test/m12-windows-validation-budget.sh; then
    exit 1
fi
test ! -e "$work/invalid-budget"
printf '%s\n' 'M12 phase, timeout reserve, and diagnostics checks passed.'
