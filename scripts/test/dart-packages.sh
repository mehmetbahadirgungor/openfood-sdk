#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
source scripts/package/native-platform.sh
root=$PWD
web=false
flutter=false
case "${1:-}" in
    '') ;;
    --web) web=true; shift ;;
    --flutter) web=true; flutter=true; shift ;;
esac
if [[ $# != 0 && ! ($# == 2 && $1 == --archives) ]]; then
    printf '%s\n' 'Usage: dart-packages.sh [--web|--flutter] [--archives directory]' >&2
    exit 2
fi
openfood_native_platform
dart=$(command -v -- "${DART:-dart}")
python=${HOST_PYTHON:-python3}

if [[ ${OPENFOOD_SKIP_CARGO_LIBRARY_TEST:-0} != 1 ]]; then
    core_dependencies=$(cargo tree --locked -p openfood-dart-bridge --edges normal --prefix none)
    if [[ "$core_dependencies" == *'openfood-off '* || "$core_dependencies" == *'openfood-usda '* ]]; then
        printf '%s\n' 'The core Dart bridge must install independently of official providers.' >&2
        exit 1
    fi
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
mkdir -p "$work/archives" "$work/tools" "$work/runtime"
consumer_path="$work/tools"
if [[ $native_os == win ]]; then
    consumer_path=/usr/bin
else
    ln -s "$(command -v chmod)" "$work/tools/chmod"
    if [[ $native_os == osx ]]; then
        # The Dart SDK rewrites install names and signs libraries bundled by build hooks.
        for tool in codesign install_name_tool otool; do
            ln -s "$(command -v "$tool")" "$work/tools/$tool"
        done
    fi
fi
cat > "$work/sdk.dart" <<'DART'
import 'dart:io';

void main() => print(Platform.resolvedExecutable);
DART
dart_vm=$("$dart" "$work/sdk.dart")
if [[ $native_os == win ]]; then dart_vm=$(cygpath -u -- "${dart_vm%$'\r'}"); fi
if [[ ! -x "$dart_vm" ]]; then
    printf '%s\n' 'Could not locate the installed Dart VM.' >&2
    exit 1
fi

if [[ $# == 2 ]]; then
    archives=$(cd -- "$2" && pwd)
else
    archives="$work/dist"
    if [[ $web == true ]]; then
        bash scripts/package/dart.sh --web "$archives"
    else
        bash scripts/package/dart.sh "$archives"
    fi
fi
for name in openfood openfood_off openfood_usda; do
    stage="$work/staging/$name"
    mkdir -p "$stage"
    version=$(sed -n 's/^version: //p' "packages/dart/$name/pubspec.yaml")
    cp -- "$archives/$name-$version.tar.gz" "$work/archives/$name.tar.gz"
    tar -xzf "$work/archives/$name.tar.gz" -C "$stage"
done

# Resolve runtime dependencies for this Dart version without changing the SDK's development lockfile.
cat > "$work/runtime/pubspec.yaml" <<'YAML'
name: openfood_registry_dependencies
publish_to: none
environment:
  sdk: '>=3.10.0 <4.0.0'
dependencies:
  openfood: {path: ../staging/openfood}
YAML
(
    cd "$work/runtime"
    "$dart_vm" pub get
    "$dart_vm" pub deps --json > "$work/graph.json"
)
"$python" "$root/tests/integration/dart-packages/registry.py" "$work" \
    "$work/runtime/.dart_tool/package_config.json" "$work/graph.json" \
    "$work/port" > "$work/registry.log" 2>&1 &
registry_pid=$!
for _ in {1..600}; do
    if [[ -s "$work/port" ]]; then break; fi
    if ! kill -0 "$registry_pid" 2>/dev/null; then break; fi
    sleep 0.1
done
if [[ ! -s "$work/port" ]]; then
    if kill -0 "$registry_pid" 2>/dev/null; then
        printf 'Timed out waiting for local Dart registry (pid=%s) to publish port.\n' "$registry_pid" >&2
    else
        printf 'Local Dart registry (pid=%s) exited before publishing port.\n' "$registry_pid" >&2
    fi
    cat "$work/registry.log" >&2
    exit 1
fi
registry="http://127.0.0.1:$(cat "$work/port")"

for scenario in core off usda providers; do
    consumer="$work/$scenario"
    mkdir -p "$consumer/bin"
    case "$scenario" in
        off|usda)
            provider="openfood_$scenario"
            if [[ $scenario == off ]]; then
                construct="OpenFoodFactsProvider.fromPackage(userAgent: 'OpenFood fixture/0.1 (contact@example.invalid)', productBase: loopback, searchBase: loopback)"
            else
                construct="UsdaProvider.proxyFromPackage(baseUrl: loopback.replace(path: '/fdc/v1'))"
            fi
            cat > "$consumer/bin/main.dart" <<DART
import 'package:openfood/openfood.dart';
import 'package:$provider/$provider.dart';

Future<void> main() async {
  final loopback = Uri.parse('https://127.0.0.1:9');
  final provider = await $construct;
  final client = await OpenFoodClient.create(providers: [provider]);
  try {
    if ((await client.providers).single.id != '$scenario') {
      throw StateError('Unexpected installed provider');
    }
    final result = await client.getById('fixture.invalid', provider: '$scenario');
    if (result.providerResults.single.outcome.error?.code != ErrorCode.invalidRequest) {
      throw StateError('Expected a typed provider error');
    }
  } finally {
    await client.close();
  }
  print('PASS independently installed $provider');
}
DART
            ;;
        *) cp "$root/tests/integration/dart-packages/$scenario.dart" "$consumer/bin/main.dart" ;;
    esac
    cat > "$consumer/pubspec.yaml" <<'YAML'
name: openfood_archive_consumer
publish_to: none
environment:
  sdk: '>=3.10.0 <4.0.0'
dependencies:
  openfood: ^0.1.0
YAML
    case "$scenario" in
        off|usda) printf '  openfood_%s: ^0.1.0\n' "$scenario" >> "$consumer/pubspec.yaml" ;;
        providers) printf '%s\n' '  openfood_off: ^0.1.0' '  openfood_usda: ^0.1.0' >> "$consumer/pubspec.yaml" ;;
    esac
    (
        cd "$consumer"
        export PATH="$consumer_path"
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
    if ! grep -F "GET /archive/$name HTTP/" "$work/registry.log" >/dev/null; then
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

(
    cd "$work/providers"
    export PATH="$consumer_path"
    export PUB_HOSTED_URL="$registry" PUB_CACHE="$work/pub-cache"
    export NO_PROXY=127.0.0.1
    "$dart_vm" build cli --output "$work/build" --target bin/main.dart
)
# Run a copy elsewhere, so the executable cannot find libraries in the package or build directory.
mkdir "$work/deployed"
mv "$work/build/bundle" "$work/deployed/app"
mv "$work/pub-cache" "$work/pub-cache.unavailable"
(
    cd "$work/deployed"
    "./app/bin/main$exe_suffix"
    printf '%s\n' 'PASS relocated Dart AOT bundle with libraries from build hooks'
)
mv "$work/pub-cache.unavailable" "$work/pub-cache"

if [[ $web == true ]]; then
    site="$work/site"
    mkdir -p "$site/pkg"
    cp "$root/tests/integration/dart-packages/web.dart" "$work/providers/bin/web.dart"
    cp "$root/packages/dart/openfood/test/browser/index.html" "$site/"
    cp "$root/tests/integration/dart-packages/web_start.mjs" "$site/start.mjs"
    cp "$root/tests/fixtures/off/product.json" "$root/tests/fixtures/usda/foundation-detail.json" "$site/"

    "$python" - "$work/providers/.dart_tool/package_config.json" "$site/pkg" <<'PY'
import json
from pathlib import Path
from shutil import copy2
import sys
from urllib.parse import urljoin, urlparse
from urllib.request import url2pathname

config, static_assets = map(Path, sys.argv[1:])
packages = {entry['name']: entry['rootUri'] for entry in json.loads(config.read_text())['packages']}
for name in ('openfood', 'openfood_off', 'openfood_usda'):
    root = Path(url2pathname(urlparse(urljoin(config.as_uri(), packages[name])).path))
    for artifact in (root / 'web').iterdir():
        copy2(artifact, static_assets / artifact.name)
PY
    (
        cd "$work/providers"
        export PATH="$consumer_path"
        export PUB_HOSTED_URL="$registry" PUB_CACHE="$work/pub-cache"
        export NO_PROXY=127.0.0.1
        "$dart_vm" compile js --no-source-maps -O2 -o "$site/main.dart.js" bin/web.dart
    )
    "$python" "$root/tests/integration/dart-packages/browser.py" "$site" "${CHROMIUM_BIN:-chromium}" \
        'PASS independent OFF and USDA Dart Web archives' chromium
    if [[ -n ${FIREFOX_BIN:-} ]]; then
        "$python" "$root/tests/integration/dart-packages/browser.py" "$site" "$FIREFOX_BIN" \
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
