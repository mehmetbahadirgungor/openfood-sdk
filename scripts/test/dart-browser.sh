#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
bindgen=${WASM_BINDGEN:-wasm-bindgen}
if [[ $("$bindgen" --version) != 'wasm-bindgen 0.2.130' ]]; then
    printf '%s\n' 'Dart Web requires wasm-bindgen 0.2.130.' >&2
    exit 1
fi

cargo build --locked -p openfood-dart-bridge --target wasm32-unknown-unknown --release
build=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
site=$(mktemp -d)
trap 'rm -rf -- "$site"' EXIT
"$bindgen" --target web --no-typescript --out-dir "$site/pkg" \
    "$build/wasm32-unknown-unknown/release/openfood_dart_bridge.wasm"
cp packages/dart/openfood/web/openfood_bootstrap.mjs "$site/pkg/"

cd packages/dart/openfood
dart pub get --offline
dart compile js --no-source-maps -O2 -o "$site/main.dart.js" test/browser/smoke.dart
cp test/browser/index.html test/browser/start.mjs "$site/"
python3 - "$site" "${CHROMIUM_BIN:-chromium}" <<'PY'
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from queue import Empty, Queue
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Thread

directory, chrome = sys.argv[1:]
results = Queue()

class SmokeHandler(SimpleHTTPRequestHandler):
    def do_POST(self):
        if self.path != '/verification':
            self.send_error(404)
            return
        size = int(self.headers.get('Content-Length', 0))
        if not 1 <= size <= 4096:
            self.send_error(400)
            return
        results.put(self.rfile.read(size).decode('utf-8'))
        self.send_response(204)
        self.end_headers()

handler = partial(SmokeHandler, directory=directory)
with ThreadingHTTPServer(('127.0.0.1', 0), handler) as server, TemporaryDirectory(ignore_cleanup_errors=True) as profile:
    Thread(target=server.serve_forever, daemon=True).start()
    url = f'http://127.0.0.1:{server.server_port}/'
    browser = subprocess.Popen([
        chrome, '--headless', '--disable-dev-shm-usage', '--disable-background-networking',
        '--disable-breakpad', '--disable-crash-reporter',
        f'--user-data-dir={profile}', url,
    ], stdout=subprocess.DEVNULL)
    try:
        result = results.get(timeout=30)
    except Empty:
        raise SystemExit(f'Browser did not finish the OpenFood smoke test (exit={browser.poll()})')
    finally:
        if browser.poll() is None:
            browser.terminate()
            try:
                browser.wait(timeout=5)
            except subprocess.TimeoutExpired:
                browser.kill()
                browser.wait()
    if result != 'PASS OpenFood Dart browser bridge':
        raise SystemExit(result)
    print(result)
PY
