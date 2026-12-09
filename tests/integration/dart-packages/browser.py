"""Run the served Dart app until it reports its terminal result."""

from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
from queue import Empty, Queue
import socket
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Thread
import time
from urllib.error import HTTPError, URLError
from urllib.request import ProxyHandler, Request, build_opener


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
local_http = build_opener(ProxyHandler({}))


def webdriver(base, command, method='GET', body=None):
    data = None if body is None else json.dumps(body).encode()
    request = Request(base + command, data=data, method=method, headers={'Content-Type': 'application/json'})
    try:
        with local_http.open(request, timeout=20) as response:
            return json.load(response)['value']
    except HTTPError as error:
        detail = json.load(error)['value'].get('message', 'No WebDriver error message')
        raise RuntimeError(f'Safari WebDriver {method} {command.split("/")[-1]} failed: {detail}') from error


def safari_result(browser_url):
    with socket.socket() as listener:
        listener.bind(('127.0.0.1', 0))
        port = listener.getsockname()[1]
    base = f'http://127.0.0.1:{port}'
    driver = subprocess.Popen([executable, '-p', str(port)], stdout=subprocess.DEVNULL)
    session = None
    try:
        until = time.monotonic() + 10
        while True:
            try:
                if webdriver(base, '/status')['ready']:
                    break
            except URLError:
                pass
            if driver.poll() is not None or time.monotonic() >= until:
                raise RuntimeError('Safari WebDriver did not start; verify Allow Remote Automation and a GUI session')
            time.sleep(0.1)
        result = webdriver(base, '/session', 'POST', {'capabilities': {'alwaysMatch': {'browserName': 'safari'}}})
        session = '/session/' + result['sessionId']
        safari_version = result['capabilities']['browserVersion']
        print(f'Safari {safari_version}')
        webdriver(base, session + '/url', 'POST', {'url': browser_url})
        return results.get(timeout=30)
    finally:
        try:
            if session is not None and driver.poll() is None:
                webdriver(base, session, 'DELETE')
        finally:
            stop_browser(driver)


def stop_browser(browser):
    if browser.poll() is None:
        browser.terminate()
        try:
            browser.wait(timeout=5)
        except subprocess.TimeoutExpired:
            browser.kill()
            browser.wait()


with ThreadingHTTPServer(('127.0.0.1', 0), handler) as server, TemporaryDirectory(ignore_cleanup_errors=True) as profile:
    Thread(target=server.serve_forever, daemon=True).start()
    url = f'http://127.0.0.1:{server.server_port}/'
    if engine == 'safari':
        try:
            result = safari_result(url)
        except Empty as error:
            raise SystemExit('Safari did not report a terminal OpenFood smoke result') from error
    else:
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
            stop_browser(browser)
    if result != expected:
        raise SystemExit(result)
    print(result)
