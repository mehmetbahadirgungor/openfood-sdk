#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
tsc="${TSC:-tsc}"
node="$(command -v node)"
cargo build --locked --manifest-path "$root/Cargo.toml" --target-dir "$work/target"
mkdir "$work/consumer"
cp -r "$root/core" "$work/core"
cp "$work/target/debug/libopenfood_poc_node.so" "$work/core/core.node"
for package in "$work/core" "$root/providers/off" "$root/providers/usda"; do
  npm pack --pack-destination "$work" "$package"
done
cd "$work/consumer"
npm install --offline --ignore-scripts "$work"/*.tgz
cp "$root"/consumer.{ts,cjs} .
"$tsc" --strict --noEmit consumer.ts
PATH="$work/consumer" "$node" consumer.cjs
