#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
source scripts/package/native-platform.sh
source scripts/package/new-output-directory.sh
source scripts/test/m12-dotnet.sh
source scripts/test/m12-phases.sh
openfood_native_platform

if [[ $# != 2 && !( $# == 3 && $3 == --stage-only ) ]]; then
    printf '%s\n' 'Usage: m12-native.sh <new-evidence-dir> <accepted-candidate-sha> [--stage-only]' >&2
    exit 2
fi
candidate=$2
revision=${GITHUB_SHA:-$(git rev-parse HEAD)}
test "$revision" = "$(git rev-parse HEAD)"
if [[ ! $candidate =~ ^[a-f0-9]{40}$ ]] || ! git merge-base --is-ancestor "$candidate" HEAD; then
    printf '%s\n' 'The accepted candidate must be an ancestor of the validation revision.' >&2
    exit 2
fi
if ! git diff --quiet "$candidate" HEAD -- Cargo.toml Cargo.lock rust-toolchain.toml \
    LICENSE-MIT LICENSE-APACHE THIRD_PARTY_NOTICES.txt crates bindings \
    packages ':(exclude,glob)packages/**/tests/**'; then
    printf '%s\n' 'The SDK sources, dependency lock or licenses differ from the accepted candidate.' >&2
    exit 1
fi
openfood_new_output_directory "$1"
stage=$(cd -- "$1" && pwd)
packages="$stage/packages"
mkdir "$stage/logs" "$packages"
export M12_PHASE_TIMINGS="$stage/phase-timings.tsv"
printf 'phase\tevent\tutc\tduration_seconds\texit_code\n' > "$M12_PHASE_TIMINGS"
python=${PYTHON:-python3}
export PYO3_PYTHON="$python"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$root/target/m12-native}"
export HOST_PYTHON="${HOST_PYTHON:-$python}"
if [[ $native_os == win && $HOST_PYTHON == [A-Za-z]:* ]]; then
    HOST_PYTHON=$("$host_cygpath" -u -- "$HOST_PYTHON")
fi

check_architectures() {
    if [[ $native_os == win ]]; then
        expected_node="win32-$native_arch"
    else
        expected_node="linux-$native_arch"
    fi
    [[ $(node -e 'process.stdout.write(`${process.platform}-${process.arch}`)') == "$expected_node" ]]
    expected_machine=$native_arch
    "$python" - "$expected_machine" <<'PY'
import platform
import sys
machine = platform.machine().lower()
aliases = {"x86_64": "x64", "amd64": "x64", "aarch64": "arm64", "arm64": "arm64"}
if aliases.get(machine) != sys.argv[1]:
    raise SystemExit(f"Unexpected Python process architecture: {machine}")
PY
    java_properties=$("${JAVA:-java}" -XshowSettings:properties -version 2>&1)
    grep -Eq "os.arch = $(if [[ $native_arch == arm64 ]]; then printf '%s' '(aarch64|arm64)'; else printf '%s' '(amd64|x86_64)'; fi)" <<< "$java_properties"
    DOTNET=$(command -v -- "${DOTNET:-dotnet}")
    export DOTNET OPENFOOD_M12_DOTNET=1
    m12_verify_dotnet "$DOTNET"
    dotnet_info=$("$DOTNET" --info)
    grep -Eq "Architecture:[[:space:]]+$native_arch[[:space:]]*$" <<< "$dotnet_info"
    dart_version=$("${DART:-dart}" --version 2>&1)
    grep -Fq "on \"$dart_abi\"" <<< "$dart_version"
    {
        printf 'Rust %s %s\n' "$(rustc --version | cut -d' ' -f2)" "$native_host"
        printf 'Node %s %s\n' "$(node -e 'process.stdout.write(process.version)')" "$expected_node"
        printf 'CPython %s %s\n' "$("$python" -c 'import platform, sys; sys.stdout.write(platform.python_version())')" "$native_arch"
        printf 'Dart %s %s\n' "$(cut -d' ' -f4 <<< "$dart_version")" "$dart_abi"
        printf 'JVM 17 Kotlin 2.2.21 %s\n' "$jna_resource"
        printf 'dotnet %s %s\n' "$("$DOTNET" --version | tr -d '\r')" "$native_rid"
    } > "$stage/logs/toolchains.txt"
}
m12_phase architecture '' check_architectures
DOTNET=$(command -v -- "${DOTNET:-dotnet}")
export DOTNET OPENFOOD_M12_DOTNET=1
df -h "$root" "${RUNNER_TEMP:-/tmp}" >&2 || true

check_msrv() {
    local msrv="1.91.0-$native_host"
    rustup toolchain install "$msrv" --profile minimal
    cargo "+$msrv" check --locked --workspace --all-targets --all-features
}
m12_phase rust-msrv "$stage/logs/rust-msrv.txt" check_msrv
OPENFOOD_VERIFIED_ARCHIVES="$packages/cargo" m12_phase cargo "$stage/logs/cargo.txt" bash scripts/test/rust-packages.sh

for ecosystem in dart python javascript jvm dotnet; do
    m12_phase "$ecosystem-packaging" "$stage/logs/$ecosystem-packaging.txt" bash "scripts/package/$ecosystem.sh" "$packages/$ecosystem"
    case "$ecosystem" in
        dart) m12_phase dart "$stage/logs/dart.txt" bash scripts/test/dart-packages.sh --archives "$packages/dart" ;;
        python|javascript) m12_phase "$ecosystem" "$stage/logs/$ecosystem.txt" "$python" scripts/test/m12-installed.py "$ecosystem" "$packages/$ecosystem" ;;
        *) m12_phase "$ecosystem" "$stage/logs/$ecosystem.txt" bash "scripts/test/$ecosystem-packages.sh" "$packages/$ecosystem" ;;
    esac
done

# JVM packaging built this generator from the same checkout. The compatibility
# libraries still get their own test CA build, and benchmarks still build release libraries.
export OPENFOOD_M12_BINDGEN="$(cd -- "$CARGO_TARGET_DIR" && pwd)/debug/openfood-bindgen$exe_suffix"
test -x "$OPENFOOD_M12_BINDGEN"
m12_phase compatibility "$stage/logs/compatibility.txt" bash scripts/test/compatibility.sh rust dart python javascript jvm dotnet
# Reclaim temporary test-CA debug builds before benchmarks compile bench-tls on tight runners.
rm -rf -- "$root/target/compatibility"
df -h "$root" "${RUNNER_TEMP:-/tmp}" >&2 || true
OPENFOOD_BENCH_SWIFT=0 m12_phase benchmarks "$stage/logs/benchmark.txt" bash scripts/test/release-benchmarks.sh
rm -rf -- "$CARGO_TARGET_DIR/bench-tls"
df -h "$root" "${RUNNER_TEMP:-/tmp}" >&2 || true

if [[ ${3:-} != --stage-only ]]; then
    GITHUB_SHA="$revision" bash scripts/test/m12-native-finalize.sh "$stage" "$candidate"
fi
