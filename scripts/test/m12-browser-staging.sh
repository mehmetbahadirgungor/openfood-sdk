#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
source scripts/package/new-output-directory.sh
source scripts/test/m12-tools.sh
if [[ $# != 3 ]]; then
    printf 'Usage: %s <verified Dart archives> <verified npm archives> <new site directory>\n' "$0" >&2
    exit 2
fi
m12_require_commands node npm python3 tar "${DART:-dart}"
dart_archives=$(cd -- "$1" && pwd)
npm_archives=$(cd -- "$2" && pwd)
dart=$(command -v -- "${DART:-dart}")
if [[ $dart == */* && $dart != /* ]]; then dart="$root/$dart"; fi
openfood_new_output_directory "$3"
site=$(cd -- "$3" && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

mkdir -p "$site/pkg" "$site/node_modules" "$work/npm" "$work/dart/packages"
fixture="$root/tests/integration/browser-staging"
cp -- "$fixture/"{index.html,start.mjs,settings.mjs} "$site/"
cp -- "$fixture/main.dart" "$work/dart/"
packages=(openfood openfood-off openfood-usda)
archives=()
for package in "${packages[@]}"; do
    archives+=("$npm_archives/$package-0.1.0.tgz")
    name=${package//-/_}
    mkdir -- "$work/dart/packages/$name"
    tar -xzf "$dart_archives/$name-0.1.0.tar.gz" -C "$work/dart/packages/$name" \
        ./pubspec.yaml ./lib ./web
    cp -- "$work/dart/packages/$name/web/"*.{mjs,js,wasm} "$site/pkg/"
done
npm install --prefix "$work/npm" --offline --ignore-scripts --no-audit --no-fund --package-lock=false "${archives[@]}"
for package in "${packages[@]}"; do
    installed="$work/npm/node_modules/$package"
    mkdir -- "$site/node_modules/$package"
    cp -- "$installed/browser.mjs" "$site/node_modules/$package/"
    cp -R -- "$installed/wasm" "$site/node_modules/$package/"
    if [[ -d "$installed/dist" ]]; then cp -R -- "$installed/dist" "$site/node_modules/$package/"; fi
    cp -- "$installed/"{LICENSE-MIT,LICENSE-APACHE,THIRD_PARTY_NOTICES.txt} "$site/node_modules/$package/"
done
cat > "$work/dart/pubspec.yaml" <<'YAML'
name: openfood_staging_consumer
publish_to: none
environment:
  sdk: '>=3.10.0 <4.0.0'
dependencies:
  openfood:
    path: packages/openfood
  openfood_off:
    path: packages/openfood_off
  openfood_usda:
    path: packages/openfood_usda
dependency_overrides:
  openfood:
    path: packages/openfood
YAML
(
    cd -- "$work/dart"
    "$dart" pub get
    "$dart" compile js --no-source-maps -O2 -o main.dart.js main.dart
)
cp -- "$work/dart/main.dart.js" "$site/"
cp -- "$fixture/staging-settings.example.json" "$site/"
python3 - "$site/index.html" <<'PY'
from pathlib import Path
import base64
import hashlib
import sys

html = Path(sys.argv[1]).read_bytes()
content = html.split(b'<script type="importmap">', 1)[1].split(b'</script>', 1)[0]
print("CSP import-map hash: 'sha256-" + base64.b64encode(hashlib.sha256(content).digest()).decode() + "'")
PY
printf 'Staged installed browser consumers in %s\n' "$site"
