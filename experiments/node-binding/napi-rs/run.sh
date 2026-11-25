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
case "$(uname -s)" in
  Linux) library=libopenfood_poc_node.so ;;
  Darwin) library=libopenfood_poc_node.dylib ;;
  MINGW*|MSYS*|CYGWIN*) library=openfood_poc_node.dll ;;
  *) echo "Unsupported host: $(uname -s)" >&2; exit 2 ;;
esac
cp "$work/target/debug/$library" "$work/core/core.node"
for package in "$work/core" "$root/providers/off" "$root/providers/usda"; do
  npm pack --pack-destination "$work" "$package"
done
cd "$work/consumer"
npm install --offline --ignore-scripts "$work"/*.tgz
cp "$root"/consumer.{ts,cjs} .
"$tsc" --strict --noEmit consumer.ts
PATH="$work/consumer" "$node" --expose-gc consumer.cjs
