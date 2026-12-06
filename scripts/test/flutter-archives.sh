#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
work=$1
app="$work/flutter"
fixture="$root/tests/integration/dart-packages"
flutter_bin=$(command -v flutter)
mkdir -p "$app" "$work/flutter-tools"
for tool in bash sh git dirname basename readlink realpath uname which flock awk cat chmod cmp cp \
    cut date env file find grep head id install ln mkdir mktemp mv rm sed sleep sort stat tail tar \
    touch tr unzip wc xargs cmake ninja make pkg-config cc c++ gcc g++ clang clang++ as ld \
    objcopy readelf strip ar ranlib; do
    if executable=$(type -P "$tool"); then
        ln -s "$executable" "$work/flutter-tools/$tool"
    fi
done
cp -R examples/flutter/lib examples/flutter/test examples/flutter/linux examples/flutter/web "$app/"
cp examples/flutter/pubspec.yaml examples/flutter/analysis_options.yaml "$app/"
rm -rf -- "$app/linux/flutter/ephemeral"
cp "$fixture/providers.dart" "$app/test/archived_providers.dart"
cp "$fixture/flutter_native_test.dart" "$app/test/"
cp "$fixture/flutter_web.dart" "$app/lib/"
cp "$fixture/flutter_start.mjs" "$app/web/"
cp -R "$work/site/pkg" "$app/web/"

python3 - "$work" "$app" <<'PY'
import json
from pathlib import Path
import sys
from urllib.parse import unquote, urljoin, urlparse

import yaml

work, app = map(Path, sys.argv[1:])
config = work / 'providers/.dart_tool/package_config.json'
packages = {entry['name']: entry['rootUri'] for entry in json.loads(config.read_text())['packages']}
manifest = app / 'pubspec.yaml'
pubspec = yaml.safe_load(manifest.read_text())
for name in ('openfood', 'openfood_off', 'openfood_usda'):
    package_root = Path(unquote(urlparse(urljoin(config.as_uri(), packages[name])).path))
    pubspec['dependencies'][name] = {'path': str(package_root)}
stems = {'openfood': 'openfood_dart_bridge', 'openfood_off': 'openfood_off_native', 'openfood_usda': 'openfood_usda_native'}
paths = [str(Path(pubspec['dependencies'][name]['path']) / f'lib/src/native/linux_x64/lib{stem}.so')
         for name, stem in stems.items()]
(work / 'flutter-libraries').write_text('\n'.join(paths) + '\n')
pubspec['dependency_overrides'] = {'openfood': pubspec['dependencies']['openfood']}
manifest.write_text(yaml.safe_dump(pubspec, sort_keys=False))

index = app / 'web/index.html'
text = index.read_text()
loader = '<script src="flutter_bootstrap.js" async></script>'
if text.count(loader) != 1:
    raise SystemExit('Expected the example Flutter Web entry script')
index.write_text(text.replace(loader, '<script type="module" src="flutter_start.mjs"></script>'))
PY

(
    cd "$app"
    export PATH="$work/flutter-tools"
    for tool in cargo rustc rustup; do
        if command -v "$tool" >/dev/null 2>&1; then
            printf '%s\n' "Unexpected Rust tool on Flutter consumer PATH: $tool" >&2
            exit 1
        fi
    done
    "$flutter_bin" pub get --offline
    "$flutter_bin" analyze --no-pub
    readarray -t native_libraries < "$work/flutter-libraries"
    OPENFOOD_DART_LIBRARY="${native_libraries[0]}" OPENFOOD_OFF_LIBRARY="${native_libraries[1]}" \
        OPENFOOD_USDA_LIBRARY="${native_libraries[2]}" "$flutter_bin" test --no-pub
    "$flutter_bin" build linux --release --no-pub
    for lib_name in libopenfood_dart_bridge.so libopenfood_off_native.so libopenfood_usda_native.so; do
        if [[ ! -f "build/linux/x64/release/bundle/lib/$lib_name" ]]; then
            printf 'Flutter Linux bundle missing automatically installed native library: %s\n' "$lib_name" >&2
            exit 1
        fi
    done
    "$flutter_bin" build web --release --no-web-resources-cdn --no-pub --target lib/flutter_web.dart
)

python3 "$fixture/browser.py" "$app/build/web" "${CHROMIUM_BIN:-chromium}" \
    'PASS standalone Flutter Web with installed OpenFood archives' chromium
if [[ -n ${FIREFOX_BIN:-} ]]; then
    python3 "$fixture/browser.py" "$app/build/web" "$FIREFOX_BIN" \
        'PASS standalone Flutter Web with installed OpenFood archives' firefox
fi
