#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
source scripts/package/native-platform.sh
source scripts/package/new-output-directory.sh
source scripts/test/m12-dotnet.sh
openfood_native_platform

if [[ $# != 2 ]]; then
    printf '%s\n' 'Usage: m12-native.sh <new-evidence-dir> <accepted-candidate-sha>' >&2
    exit 2
fi
candidate=$2
revision=${GITHUB_SHA:-$(git rev-parse HEAD)}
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
python=${PYTHON:-python3}
export PYO3_PYTHON="$python"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$root/target/m12-native}"
export HOST_PYTHON="${HOST_PYTHON:-$python}"
if [[ $native_os == win && $HOST_PYTHON == [A-Za-z]:* ]]; then
    HOST_PYTHON=$("$host_cygpath" -u -- "$HOST_PYTHON")
fi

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

msrv="1.91.0-$native_host"
rustup toolchain install "$msrv" --profile minimal
cargo "+$msrv" check --locked --workspace --all-targets --all-features 2>&1 | tee "$stage/logs/rust-msrv.txt"
OPENFOOD_VERIFIED_ARCHIVES="$packages/cargo" bash scripts/test/rust-packages.sh 2>&1 | tee "$stage/logs/cargo.txt"

bash scripts/package/dart.sh "$packages/dart"
bash scripts/test/dart-packages.sh --archives "$packages/dart" 2>&1 | tee "$stage/logs/dart.txt"
bash scripts/package/python.sh "$packages/python"
"$python" scripts/test/m12-installed.py python "$packages/python" 2>&1 | tee "$stage/logs/python.txt"
bash scripts/package/javascript.sh "$packages/javascript"
"$python" scripts/test/m12-installed.py javascript "$packages/javascript" 2>&1 | tee "$stage/logs/javascript.txt"
bash scripts/package/jvm.sh "$packages/jvm"
bash scripts/test/jvm-packages.sh "$packages/jvm" 2>&1 | tee "$stage/logs/jvm.txt"
bash scripts/package/dotnet.sh "$packages/dotnet"
bash scripts/test/dotnet-packages.sh "$packages/dotnet" 2>&1 | tee "$stage/logs/dotnet.txt"
"$python" scripts/package/verify-release-candidate.py 0.1.0 "$packages" --native-desktop
(cd -- "$packages" && sha256sum --strict --check SHA256SUMS.txt)

bash scripts/test/compatibility.sh rust dart python javascript jvm dotnet 2>&1 | tee "$stage/logs/compatibility.txt"
OPENFOOD_BENCH_SWIFT=0 bash scripts/test/release-benchmarks.sh 2>&1 | tee "$stage/logs/benchmark.txt"

"$python" scripts/test/m12-evidence.py record --stage "$stage" --candidate "$candidate" --revision "$revision" \
    --channel 'GitHub Actions standard' --target "$native_rid" \
    --toolchain "Rust $(rustc --version | cut -d' ' -f2) $native_host" \
    --toolchain "Node $(node -e 'process.stdout.write(process.version)') $expected_node" \
    --toolchain "CPython $("$python" -c 'import platform, sys; sys.stdout.write(platform.python_version())') $native_arch" \
    --toolchain "Dart $(cut -d' ' -f4 <<< "$dart_version") $dart_abi" \
    --toolchain "JVM 17 Kotlin 2.2.21 $jna_resource" \
    --toolchain "dotnet $("$DOTNET" --version | tr -d '\r') $native_rid"
"$python" scripts/test/m12-evidence.py verify --stage "$stage" --candidate "$candidate" --revision "$revision" \
    --channel 'GitHub Actions standard' --target "$native_rid"
