#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
if [[ $# != 2 || $(uname -s) != Darwin ]]; then
    printf '%s\n' 'Usage on macOS: bash scripts/test/m12-apple.sh <desktop|simulator|safari> <existing-evidence-directory>' >&2
    exit 2
fi
batch=$1
stage=$(cd -- "$2" && pwd)
export MACOSX_DEPLOYMENT_TARGET=13.0

case "$batch" in
    desktop)
        # Archive consumers resolve only the fresh artifacts staged by this run.
        OPENFOOD_VERIFIED_ARCHIVES="$stage/cargo" bash scripts/test/rust-packages.sh
        cargo +1.91.0 check --locked --workspace --all-targets --all-features
        python3 scripts/package/third-party-notices.py --check

        bash scripts/package/swift.sh "$stage/swift"
        bash scripts/test/swift-packages.sh "$stage/swift"
        bash scripts/test/m12-swift-ios.sh "$stage/swift"
        bash scripts/package/dotnet.sh "$stage/dotnet"
        bash scripts/test/dotnet-packages.sh "$stage/dotnet"
        bash scripts/package/jvm.sh "$stage/jvm"
        bash scripts/test/jvm-packages.sh "$stage/jvm"
        bash scripts/package/python.sh "$stage/python"
        "${PYTHON:-python3}" scripts/test/m12-installed.py python "$stage/python"
        bash scripts/package/javascript.sh "$stage/javascript"
        "${PYTHON:-python3}" scripts/test/m12-installed.py javascript "$stage/javascript"
        bash scripts/package/dart.sh --web "$stage/dart"
        (cd packages/dart/openfood && "${DART:-dart}" pub get)
        bash scripts/test/dart-packages.sh --archives "$stage/dart"

        bash scripts/test/compatibility.sh
        bash scripts/test/release-benchmarks.sh | tee "$stage/platform-benchmark.txt"
        ;;
    simulator)
        bash scripts/test/m12-flutter-ios.sh simulator "$stage"
        ;;
    safari)
        bash scripts/test/m12-safari.sh "$stage"
        ;;
    *) printf 'Unknown Apple validation batch: %s\n' "$batch" >&2; exit 2 ;;
esac
