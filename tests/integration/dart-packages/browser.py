"""Run the served Dart app until it reports its terminal result."""

from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from queue import Empty, Queue
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Thread


directory, executable, expected, engine = sys.argv[1:]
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
        result = self.rfile.read(size).decode('utf-8')
        self.send_response(204)
        self.end_headers()
        results.put(result)


handler = partial(SmokeHandler, directory=directory)
with ThreadingHTTPServer(('127.0.0.1', 0), handler) as server, TemporaryDirectory(ignore_cleanup_errors=True) as profile:
    Thread(target=server.serve_forever, daemon=True).start()
    url = f'http://127.0.0.1:{server.server_port}/'
    if engine == 'firefox':
        command = [executable, '--headless', '--no-remote', '--profile', profile, url]
    elif engine == 'chromium':
        command = [executable, '--headless', '--disable-dev-shm-usage', '--disable-background-networking',
                   '--disable-breakpad', '--disable-crash-reporter', f'--user-data-dir={profile}', url]
    else:
        raise SystemExit(f'Unknown browser engine: {engine}')
    browser = subprocess.Popen(command, stdout=subprocess.DEVNULL)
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
    if result != expected:
        raise SystemExit(result)
    print(result)
