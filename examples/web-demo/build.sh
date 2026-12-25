#!/usr/bin/env bash
# Assembles the static demo from the published npm packages.
set -euo pipefail

if [[ $# != 1 || -e $1 ]]; then
    printf 'Usage: %s <new-output-directory>\n' "$0" >&2
    exit 2
fi
version=${OPENFOOD_VERSION:-0.1.0}
source=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
mkdir -p -- "$1"
output=$(cd -- "$1" && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

cd -- "$work"
npm pack --silent "openfood@$version" "openfood-off@$version" > /dev/null
for name in openfood openfood-off; do
    mkdir -p "$name" "$output/vendor/$name"
    tar -xzf "$name-$version.tgz" -C "$name" --strip-components=1
    # The browser build does not use the native Node.js libraries.
    cp -R "$name"/{browser.mjs,wasm,LICENSE-MIT,LICENSE-APACHE,THIRD_PARTY_NOTICES.txt} "$output/vendor/$name/"
done
cp -R openfood/dist "$output/vendor/openfood/"
cp "$source"/{index.html,style.css,app.mjs,usda-sample.json} "$output/"
printf 'Demo written to %s\n' "$output"
