#!/usr/bin/env bash
set -euo pipefail

# Finalize and seal a staged Apple M12 validation directory independently of
# the validation step so verified artifacts cannot be lost to step cleanup.

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/test/m12-phases.sh

if [[ $# != 1 ]]; then
    printf 'Usage: %s <staged-evidence-dir>\n' "$0" >&2
    exit 2
fi

stage=$(cd -- "$1" && pwd)
marker="$stage/.m12-validation-complete"
meta="$stage/.m12-finalize-meta.json"

if [[ -e $stage/M12-PROVENANCE.json || -e $stage/M12-SHA256SUMS ]]; then
    printf '%s\n' 'M12 Apple evidence has already been sealed.' >&2
    exit 1
fi
if [[ ! -f $marker ]]; then
    printf 'Apple validation completion marker is missing: %s\n' "$marker" >&2
    exit 1
fi
if [[ ! -f $meta ]]; then
    printf 'Apple finalize metadata is missing: %s\n' "$meta" >&2
    exit 1
fi

python=${PYTHON:-python3}
meta_lines=()
while IFS= read -r line; do
    meta_lines+=("$line")
done < <("$python" - "$meta" <<'PY'
import json
from pathlib import Path
import sys

data = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
for key in ("batch", "channel", "target", "candidate", "revision"):
    val = data.get(key)
    if not isinstance(val, str) or not val:
        raise SystemExit(f"Invalid finalize metadata field: {key}")
    print(val)
print("1" if data.get("swift_ios") else "0")
toolchains = data.get("toolchains")
if not isinstance(toolchains, list) or not toolchains or not all(isinstance(t, str) and t for t in toolchains):
    raise SystemExit("Invalid finalize metadata field: toolchains")
for t in toolchains:
    print(f"TOOLCHAIN:{t}")
PY
)

batch=${meta_lines[0]}
channel=${meta_lines[1]}
target=${meta_lines[2]}
candidate=${meta_lines[3]}
revision=${meta_lines[4]}
meta_swift_ios=${meta_lines[5]}
toolchains=()
for ((i = 6; i < ${#meta_lines[@]}; i++)); do
    toolchains+=(--toolchain "${meta_lines[$i]#TOOLCHAIN:}")
done

timings="$stage/phase-timings.tsv"
if [[ ! -f $timings ]]; then
    printf 'Missing phase timings file: %s\n' "$timings" >&2
    exit 1
fi

case "$batch" in
    desktop)
        required_phases=(
            cargo rust-msrv notices swift-packaging swift
            dotnet-packaging dotnet jvm-packaging jvm
            python-packaging python javascript-packaging javascript
            dart-packaging dart compatibility benchmarks package-integrity
        )
        if [[ ${OPENFOOD_APPLE_SWIFT_IOS:-$meta_swift_ios} == 1 ]]; then
            required_phases+=(swift-ios)
        fi
        ;;
    desktop-continuation)
        required_phases=(
            cargo notices dotnet-packaging jvm-packaging
            python-packaging javascript-packaging dart-packaging
            compatibility benchmarks package-integrity
        )
        ;;
    swift-ios)
        required_phases=(swift-ios)
        ;;
    *)
        printf 'Unsupported Apple finalize batch: %s\n' "$batch" >&2
        exit 2
        ;;
esac

for phase in "${required_phases[@]}"; do
    if ! grep -Eq "^${phase}[[:space:]]+finish[[:space:]].*[[:space:]]0$" "$timings"; then
        printf 'Required Apple validation phase did not finish with exit 0: %s\n' "$phase" >&2
        exit 1
    fi
done

# Remove staging-only helper files before computing M12-SHA256SUMS.
rm -f -- "$marker" "$meta"

seal_apple_evidence() {
    "$python" scripts/test/m12-evidence.py record --stage "$stage" --candidate "$candidate" --revision "$revision" \
        --channel "$channel" --target "$target" "${toolchains[@]}"
    "$python" scripts/test/m12-evidence.py verify --stage "$stage" --candidate "$candidate" --revision "$revision" \
        --channel "$channel" --target "$target"
}
unset M12_PHASE_TIMINGS
m12_phase provenance '' seal_apple_evidence
