#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/package/remap-rustflags.sh
root=$PWD
web=false
flutter=false
case "${1:-}" in
    '') ;;
    --web) web=true ;;
    --flutter) web=true; flutter=true ;;
    *) printf '%s\n' 'Usage: dart-packages.sh [--web|--flutter]' >&2; exit 2 ;;
esac
if [[ $(uname -s) != Linux || $(uname -m) != x86_64 ]]; then
    printf '%s\n' 'The Dart archive smoke test currently builds Linux x86_64 packages.' >&2
    exit 1
fi

core_dependencies=$(cargo tree --locked -p openfood-dart-bridge --edges normal --prefix none)
if [[ "$core_dependencies" == *'openfood-off '* || "$core_dependencies" == *'openfood-usda '* ]]; then
    printf '%s\n' 'The core Dart bridge must install independently of official providers.' >&2
    exit 1
fi
cargo build --locked --release -p openfood-dart-bridge -p openfood-off-native -p openfood-usda-native
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
if [[ $web == true ]]; then
    bindgen=${WASM_BINDGEN:-wasm-bindgen}
    if [[ $("$bindgen" --version) != 'wasm-bindgen 0.2.130' ]]; then
        printf '%s\n' 'Dart Web requires wasm-bindgen 0.2.130.' >&2
        exit 1
    fi
    cargo build --locked --release --target wasm32-unknown-unknown \
        -p openfood-dart-bridge -p openfood-off-web -p openfood-usda-web
fi

work=$(mktemp -d)
registry_pid=
cleanup() {
    if [[ -n $registry_pid ]]; then
        kill "$registry_pid" 2>/dev/null || true
        wait "$registry_pid" 2>/dev/null || true
    fi
    rm -rf -- "$work"
}
trap cleanup EXIT
mkdir -p "$work/archives" "$work/tools"
ln -s "$(command -v chmod)" "$work/tools/chmod"
cat > "$work/sdk.dart" <<'DART'
import 'dart:io';

void main() => print(Platform.resolvedExecutable);
DART
dart_vm=$(dart "$work/sdk.dart")
if [[ ! -x "$dart_vm" ]]; then
    printf '%s\n' 'Could not locate the installed Dart VM.' >&2
    exit 1
fi

archive() {
    local name=$1 stem=$2 web_stem=$3 stage="$work/staging/$1"
    mkdir -p "$stage/lib/src/native/linux_x64"
    cp -R "$root/packages/dart/$name/lib/." "$stage/lib/"
    cp "$root/packages/dart/$name/README.md" "$root/packages/dart/$name/pubspec.yaml" \
        "$root/packages/dart/$name/LICENSE" "$root/packages/dart/$name/CHANGELOG.md" \
        "$root/LICENSE-APACHE" "$root/LICENSE-MIT" "$root/THIRD_PARTY_NOTICES.txt" "$stage/"
    cp "$target/release/lib$stem.so" "$stage/lib/src/native/linux_x64/"
    if [[ $web == true ]]; then
        mkdir -p "$stage/web"
        "$bindgen" --target web --no-typescript --out-dir "$stage/web" \
            "$target/wasm32-unknown-unknown/release/$web_stem.wasm"
        cp "$root/packages/dart/$name/web/"*.mjs "$stage/web/"
    fi
    tar -czf "$work/archives/$name.tar.gz" -C "$stage" .
}

archive openfood openfood_dart_bridge openfood_dart_bridge
archive openfood_off openfood_off_native openfood_off_web
archive openfood_usda openfood_usda_native openfood_usda_web

(
    cd "$root/packages/dart/openfood"
    "$dart_vm" pub get --offline
    "$dart_vm" pub deps --json > "$work/graph.json"
)
python3 "$root/tests/integration/dart-packages/registry.py" "$work" \
    "$root/packages/dart/openfood/.dart_tool/package_config.json" "$work/graph.json" \
    "$work/port" > "$work/registry.log" 2>&1 &
registry_pid=$!
for _ in {1..100}; do
    if [[ -s "$work/port" ]]; then break; fi
    if ! kill -0 "$registry_pid" 2>/dev/null; then break; fi
    sleep 0.1
done
if [[ ! -s "$work/port" ]]; then
    cat "$work/registry.log" >&2
    exit 1
fi
registry="http://127.0.0.1:$(cat "$work/port")"

for scenario in core providers; do
    consumer="$work/$scenario"
    mkdir -p "$consumer/bin"
    cp "$root/tests/integration/dart-packages/$scenario.dart" "$consumer/bin/main.dart"
    cat > "$consumer/pubspec.yaml" <<'YAML'
name: openfood_archive_consumer
publish_to: none
environment:
  sdk: '>=3.10.0 <4.0.0'
dependencies:
  openfood: ^0.1.0
YAML
    if [[ $scenario == providers ]]; then
        cat >> "$consumer/pubspec.yaml" <<'YAML'
  openfood_off: ^0.1.0
  openfood_usda: ^0.1.0
YAML
    fi
    (
        cd "$consumer"
        export PATH="$work/tools"
        export PUB_HOSTED_URL="$registry" PUB_CACHE="$work/pub-cache"
        export NO_PROXY=127.0.0.1
        for tool in cargo rustc rustup; do
            if command -v "$tool" >/dev/null 2>&1; then
                printf '%s\n' "Unexpected Rust tool on consumer PATH: $tool" >&2
                exit 1
            fi
        done
        "$dart_vm" pub get
        "$dart_vm" run bin/main.dart
    )
done

for name in openfood openfood_off openfood_usda; do
    if ! rg -F "GET /archive/$name HTTP/" "$work/registry.log" >/dev/null; then
        cat "$work/registry.log" >&2
        exit 1
    fi
    archive_listing=$(tar -tzf "$work/archives/$name.tar.gz")
    for required in LICENSE CHANGELOG.md THIRD_PARTY_NOTICES.txt LICENSE-APACHE LICENSE-MIT pubspec.yaml; do
        if ! grep -Fq "./$required" <<<"$archive_listing"; then
            printf 'Dart archive %s is missing %s\n' "$name" "$required" >&2
            exit 1
        fi
    done
done

bundle="$work/bundle"
mkdir -p "$bundle/lib/openfood/linux_x64"
for name in openfood openfood_off openfood_usda; do
    cp "$work/staging/$name/lib/src/native/linux_x64/"*.so "$bundle/lib/openfood/linux_x64/"
done
(
    cd "$work/providers"
    export PATH="$work/tools"
    export PUB_HOSTED_URL="$registry" PUB_CACHE="$work/pub-cache"
    export NO_PROXY=127.0.0.1
    "$dart_vm" compile exe --output "$bundle/openfood_consumer" bin/main.dart
    cd "$bundle"
    ./openfood_consumer
    printf '%s\n' 'PASS standalone Dart AOT bundle with prebuilt SDK libraries'
)

if [[ $web == true ]]; then
    site="$work/site"
    mkdir -p "$site/pkg"
    cp "$root/tests/integration/dart-packages/web.dart" "$work/providers/bin/web.dart"
    cp "$root/packages/dart/openfood/test/browser/index.html" "$site/"
    cp "$root/tests/integration/dart-packages/web_start.mjs" "$site/start.mjs"
    cp "$root/tests/fixtures/off/product.json" "$root/tests/fixtures/usda/foundation-detail.json" "$site/"

    python3 - "$work/providers/.dart_tool/package_config.json" "$site/pkg" <<'PY'
import json
from pathlib import Path
from shutil import copy2
import sys
from urllib.parse import unquote, urljoin, urlparse

config, static_assets = map(Path, sys.argv[1:])
packages = {entry['name']: entry['rootUri'] for entry in json.loads(config.read_text())['packages']}
for name in ('openfood', 'openfood_off', 'openfood_usda'):
    root = Path(unquote(urlparse(urljoin(config.as_uri(), packages[name])).path))
    for artifact in (root / 'web').iterdir():
        copy2(artifact, static_assets / artifact.name)
PY
    (
        cd "$work/providers"
        export PATH="$work/tools"
        export PUB_HOSTED_URL="$registry" PUB_CACHE="$work/pub-cache"
        export NO_PROXY=127.0.0.1
        "$dart_vm" compile js --no-source-maps -O2 -o "$site/main.dart.js" bin/web.dart
    )
    python3 "$root/tests/integration/dart-packages/browser.py" "$site" "${CHROMIUM_BIN:-chromium}" \
        'PASS independent OFF and USDA Dart Web archives' chromium
    if [[ -n ${FIREFOX_BIN:-} ]]; then
        python3 "$root/tests/integration/dart-packages/browser.py" "$site" "$FIREFOX_BIN" \
            'PASS independent OFF and USDA Dart Web archives' firefox
    fi
fi

if [[ $flutter == true ]]; then
    bash "$root/scripts/test/flutter-archives.sh" "$work"
fi

if [[ -n ${OPENFOOD_VERIFIED_ARCHIVES:-} ]]; then
    mkdir -p -- "$OPENFOOD_VERIFIED_ARCHIVES"
    cp -- "$work/archives/"{openfood,openfood_off,openfood_usda}.tar.gz "$OPENFOOD_VERIFIED_ARCHIVES/"
fi
