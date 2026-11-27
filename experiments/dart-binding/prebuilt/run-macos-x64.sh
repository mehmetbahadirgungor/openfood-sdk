#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
dart_version="${DART_VERSION:-3.14.1}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
  echo 'This fixture targets an x86_64 macOS package running under Rosetta on Apple silicon.' >&2
  exit 2
fi
command -v arch >/dev/null
command -v curl >/dev/null
command -v unzip >/dev/null

archive="$work/dart-sdk.zip"
url="https://storage.googleapis.com/dart-archive/channels/stable/release/$dart_version/sdk/dartsdk-macos-x64-release.zip"
curl -fsSL "$url" -o "$archive"
unzip -q "$archive" -d "$work"
dart="$work/dart-sdk/bin/dart"
if ! arch -x86_64 "$dart" --version; then
  echo 'Rosetta x86_64 execution is unavailable on this macOS runner.' >&2
  exit 1
fi

export PATH="$work/dart-sdk/bin:$PATH"
export POC_RUST_TARGET=x86_64-apple-darwin
export POC_HOSTED=1
export PYTHON="${PYTHON:-python3}"
bash "$root/build-and-run.sh"
