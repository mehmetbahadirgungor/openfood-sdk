#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
if [[ $# != 1 || $(uname -s) != Darwin ]]; then
    printf '%s\n' 'Usage on macOS: bash scripts/test/m12-safari.sh <existing-evidence-directory>' >&2
    exit 2
fi
stage=$(cd -- "$1" && pwd)
driver=${SAFARIDRIVER:-/usr/bin/safaridriver}
host_python=${HOST_PYTHON:-python3}
diag_dir=${OPENFOOD_SAFARI_DIAGNOSTICS_DIR:-}
if [[ ${OPENFOOD_SAFARI_PREFLIGHT_DONE:-0} != 1 ]]; then
    if [[ -n $diag_dir ]]; then
        OPENFOOD_SAFARI_SKIP_ENABLE="${OPENFOOD_SAFARI_SKIP_ENABLE:-1}" \
            bash "$root/scripts/test/m12-safari-preflight.sh" "$diag_dir"
    else
        OPENFOOD_SAFARI_SKIP_ENABLE="${OPENFOOD_SAFARI_SKIP_ENABLE:-1}" \
            bash "$root/scripts/test/m12-safari-preflight.sh"
    fi
else
    "$driver" --version
fi
dart=$(command -v -- "${DART:-dart}")
node=$(command -v -- node)
npm=$(command -v -- npm)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

bash scripts/package/javascript.sh "$stage/javascript"
bash scripts/package/dart.sh --web "$stage/dart"
mkdir -p "$work/bin" "$work/javascript" "$work/dart/site/pkg"
ln -s -- "$node" "$work/bin/node"
ln -s -- "$npm" "$work/bin/npm"
fixture="$root/packages/javascript/openfood/tests"
cp -- "$fixture/browser.html" "$work/javascript/index.html"
cp -- "$fixture/browser-smoke.mjs" "$work/javascript/"
for site in "$work/javascript" "$work/dart/site"; do
    cp -- "$root/tests/fixtures/off/product.json" "$root/tests/fixtures/usda/foundation-detail.json" "$site/"
done
(
    cd -- "$work/javascript"
    export PATH="$work/bin"
    for tool in cargo rustc rustup; do
        if command -v "$tool" >/dev/null; then
            printf 'Unexpected Rust tool on the npm consumer PATH: %s\n' "$tool" >&2
            exit 1
        fi
    done
    "$npm" install --offline --no-audit --no-fund --ignore-scripts "$stage/javascript/"*.tgz
)
runner="$root/tests/integration/dart-packages/browser.py"
"$host_python" "$runner" "$work/javascript" "$driver" 'PASS OpenFood JavaScript browser SDK' safari

for name in openfood openfood_off openfood_usda; do
    package="$work/dart/$name"
    mkdir -- "$package"
    tar -xzf "$stage/dart/$name-0.1.0.tar.gz" -C "$package"
    cp -- "$package/web/"*.mjs "$package/web/"*.js "$package/web/"*.wasm "$work/dart/site/pkg/"
done
cat > "$work/dart/pubspec.yaml" <<'YAML'
name: openfood_safari_consumer
publish_to: none
environment:
  sdk: '>=3.10.0 <4.0.0'
dependencies:
  openfood: {path: openfood}
  openfood_off: {path: openfood_off}
  openfood_usda: {path: openfood_usda}
dependency_overrides:
  openfood: {path: openfood}
YAML
cp -- "$root/tests/integration/dart-packages/web.dart" "$work/dart/main.dart"
cp -- "$root/packages/dart/openfood/test/browser/index.html" "$work/dart/site/"
cp -- "$root/tests/integration/dart-packages/web_start.mjs" "$work/dart/site/start.mjs"
(
    cd -- "$work/dart"
    export PATH="$work/bin:/usr/bin:/bin"
    for tool in cargo rustc rustup; do
        if command -v "$tool" >/dev/null; then
            printf 'Unexpected Rust tool on the Dart consumer PATH: %s\n' "$tool" >&2
            exit 1
        fi
    done
    "$dart" pub get
    "$dart" compile js -O0 -o site/main.dart.js main.dart
)
"$host_python" "$runner" "$work/dart/site" "$driver" 'PASS independent OFF and USDA Dart Web archives' safari
