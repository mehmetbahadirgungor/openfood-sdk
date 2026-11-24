#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "Usage: bash run.sh /path/to/libpoc_native_off.so /path/to/libpoc_native_usda.so" >&2
  exit 2
fi

for command in node npm clang++; do
  if ! command -v "$command" >/dev/null 2>&1; then
    echo "Missing prerequisite: $command" >&2
    exit 1
  fi
done
if [[ ! -f /usr/include/node/node_api.h ]]; then
  echo "Missing Node-API development headers at /usr/include/node/node_api.h" >&2
  exit 1
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
output="$(mktemp -d "${TMPDIR:-/tmp}/openfood-node-poc.XXXXXXXX")"
mkdir -p "$output/packages" "$output/tarballs" "$output/consumer"
cp -R "$script_dir/packages/core" "$output/packages/core"
cp -R "$script_dir/packages/provider-off" "$output/packages/provider-off"
cp -R "$script_dir/packages/provider-usda" "$output/packages/provider-usda"
mkdir -p "$output/packages/core/native" \
  "$output/packages/provider-off/native" "$output/packages/provider-usda/native"
cp "$1" "$output/packages/provider-off/native/libpoc_native_off.so"
cp "$2" "$output/packages/provider-usda/native/libpoc_native_usda.so"

clang++ -std=c++17 -O2 -fPIC -shared -DNAPI_VERSION=8 \
  -I/usr/include/node "$script_dir/addon.cc" -ldl \
  -o "$output/packages/core/native/openfood_poc.node"

npm_cache="$output/npm-cache"
mkdir -p "$npm_cache"
for package in core provider-off provider-usda; do
  npm_config_cache="$npm_cache" npm_config_logs=false \
    npm pack --offline --ignore-scripts --pack-destination "$output/tarballs" \
    "$output/packages/$package"
done

cat > "$output/consumer/package.json" <<'JSON'
{
  "name": "openfood-poc-consumer",
  "version": "0.0.1",
  "private": true
}
JSON
cp "$script_dir/consumer-test.cjs" "$output/consumer/test.cjs"
cd "$output/consumer"
npm_config_cache="$npm_cache" npm_config_logs=false \
  npm install --offline --ignore-scripts --no-audit --no-fund \
  "$output/tarballs/openfood-poc-core-0.0.1.tgz" \
  "$output/tarballs/openfood-poc-provider-off-0.0.1.tgz" \
  "$output/tarballs/openfood-poc-provider-usda-0.0.1.tgz"

node_bin="$(readlink -f "$(command -v node)")"
runtime_path="$(dirname "$node_bin")"
for tool in cargo rustc; do
  if /usr/bin/bash -c 'PATH="$1" command -v "$2" >/dev/null 2>&1' \
      _ "$runtime_path" "$tool"; then
    echo "POC-007 runtime check must not expose $tool on PATH." >&2
    exit 2
  fi
done
env PATH="$runtime_path" "$node_bin" "$output/consumer/test.cjs"
echo "Consumer packages: $output/consumer/node_modules"
