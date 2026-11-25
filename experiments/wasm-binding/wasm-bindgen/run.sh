#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$root"
CARGO_TARGET_DIR="$work/target" wasm-pack build --target web --dev --out-dir "$work/pkg" -- --locked
cp index.html consumer.ts fixture.txt "$work"
cd "$work"
"${TSC:-tsc}" --strict --target es2022 --lib es2022,esnext.disposable,dom \
  --module es2022 --moduleResolution bundler consumer.ts
node "$root/../chromium-test.cjs" "$work" direct
