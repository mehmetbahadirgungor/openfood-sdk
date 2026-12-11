#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/package/native-platform.sh
source scripts/test/m12-phases.sh
openfood_native_platform
if [[ $# != 2 ]]; then
    printf '%s\n' 'Usage: m12-native-finalize.sh <evidence-dir> <accepted-candidate-sha>' >&2
    exit 2
fi
stage=$(cd -- "$1" && pwd)
candidate=$2
revision=${GITHUB_SHA:-$(git rev-parse HEAD)}
python=${PYTHON:-python3}
export M12_PHASE_TIMINGS="$stage/phase-timings.tsv"
if [[ -e $stage/M12-PROVENANCE.json || -e $stage/M12-SHA256SUMS ]]; then
    printf '%s\n' 'M12 evidence has already been sealed.' >&2
    exit 1
fi
for phase in architecture rust-msrv cargo dart-packaging dart python-packaging python \
    javascript-packaging javascript jvm-packaging jvm dotnet-packaging dotnet compatibility benchmarks; do
    grep -Eq "^$phase[[:space:]]+finish[[:space:]].*[[:space:]]0$" "$M12_PHASE_TIMINGS"
done

verify_packages() {
    "$python" scripts/package/verify-release-candidate.py 0.1.0 "$stage/packages" --native-desktop
    (cd -- "$stage/packages" && sha256sum --strict --check SHA256SUMS.txt)
}
m12_phase package-integrity "$stage/logs/package-integrity.txt" verify_packages

toolchains=()
while IFS= read -r toolchain; do toolchains+=(--toolchain "$toolchain"); done < "$stage/logs/toolchains.txt"
test "${#toolchains[@]}" -eq 12

# The stage is immutable after sealing, so publish provenance timing to the job log.
unset M12_PHASE_TIMINGS
seal_evidence() {
    "$python" scripts/test/m12-evidence.py record --stage "$stage" --candidate "$candidate" --revision "$revision" \
        --channel 'GitHub Actions standard' --target "$native_rid" "${toolchains[@]}"
    "$python" scripts/test/m12-evidence.py verify --stage "$stage" --candidate "$candidate" --revision "$revision" \
        --channel 'GitHub Actions standard' --target "$native_rid"
}
m12_phase provenance '' seal_evidence
