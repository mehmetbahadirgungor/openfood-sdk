#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$root"
CARGO_TARGET_DIR="$work/target" wasm-pack build --target web --dev --out-dir "$work/pkg" -- --locked
cp client.ts "$work/pkg/"
(
  cd "$work/pkg"
  "${TSC:-tsc}" --strict --target es2022 --lib es2022,esnext.disposable,dom \
    --module es2022 --moduleResolution bundler --declaration client.ts
  node <<'JS'
const fs = require('node:fs');
const manifest = JSON.parse(fs.readFileSync('package.json', 'utf8'));
manifest.module = 'client.js';
manifest.types = 'client.d.ts';
manifest.files.push('client.js', 'client.d.ts');
fs.writeFileSync('package.json', JSON.stringify(manifest, null, 2) + '\n');
JS
)
cp index.html consumer.ts fixture.txt "$work"
mkdir "$work/tarballs"
for package in "$work/pkg" "$root/providers/off" "$root/providers/usda"; do
  npm pack --pack-destination "$work/tarballs" "$package"
done
cd "$work"
npm install --offline --ignore-scripts "$work"/tarballs/*.tgz
"${TSC:-tsc}" --strict --target es2022 --lib es2022,esnext.disposable,dom \
  --module es2022 --moduleResolution bundler consumer.ts
node "$root/../chromium-test.cjs" "$work" direct
