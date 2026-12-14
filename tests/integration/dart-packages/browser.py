"""Run a served browser smoke fixture or Safari WebDriver preflight."""

from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
import math
import os
from pathlib import Path
from queue import Empty, Queue
import socket
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Thread
import time
from urllib.error import HTTPError, URLError
from urllib.request import ProxyHandler, Request, build_opener


MAX_TIMEOUT_SECONDS = 300.0
DIAGNOSTIC_TAIL_BYTES = 16 * 1024
PREFLIGHT_EXPECTED = 'PASS Safari WebDriver preflight'
PREFLIGHT_HTML = f"""<!doctype html>
<html lang="en">
<head><meta charset="utf-8"><title>OpenFood Safari Preflight</title></head>
<body>
<script type="module">
const response = await fetch('/verification', {{
  method: 'POST',
  body: {PREFLIGHT_EXPECTED!r},
}});
if (!response.ok) {{
  throw new Error('Preflight verification POST failed: ' + response.status);
}}
</script>
</body>
</html>
"""


def read_timeout(env_name, default):
    raw = os.environ.get(env_name)
    if raw is None or raw == '':
        return float(default)
    try:
        value = float(raw)
    except ValueError as error:
        raise SystemExit(f'Invalid {env_name}: {raw!r} (expected positive number)') from error
    if not math.isfinite(value) or value <= 0 or value > MAX_TIMEOUT_SECONDS:
        raise SystemExit(
            f'Invalid {env_name}: {raw!r} (expected > 0 and <= {MAX_TIMEOUT_SECONDS:g} seconds)'
        )
    return value


def read_tail(path, limit=DIAGNOSTIC_TAIL_BYTES):
    if path is None or not path.is_file():
        return ''
    data = path.read_bytes()
    if len(data) > limit:
        data = data[-limit:]
    return data.decode('utf-8', errors='replace').strip()


def record_diagnostics(diag_dir, phase, detail, driver, driver_log, elapsed):
    summary = (
        f'Safari WebDriver failure during {phase} after {elapsed:.2f}s: {detail}\n'
        f'safaridriver pid={driver.pid} returncode={driver.poll()}\n'
    )
    tail = read_tail(driver_log)
    if tail:
        summary += f'--- safaridriver output tail ---\n{tail}\n'
    if diag_dir is not None:
        diag_dir.mkdir(parents=True, exist_ok=True)
        (diag_dir / 'safari-webdriver-failure.txt').write_text(summary, encoding='utf-8')
        if driver_log is not None and driver_log.is_file():
            (diag_dir / 'safaridriver-output.log').write_bytes(
                driver_log.read_bytes()[-DIAGNOSTIC_TAIL_BYTES:]
            )
    return summary


class SmokeHandler(SimpleHTTPRequestHandler):
    results_queue = None

    def log_message(self, format, *args):
        # Keep stdout clean for structured smoke markers; write HTTP traces to stderr.
        sys.stderr.write(f'[http] {format % args}\n')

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
        self.results_queue.put(result)


local_http = build_opener(ProxyHandler({}))


def webdriver(base, command, method='GET', body=None, timeout=20.0):
    data = None if body is None else json.dumps(body).encode('utf-8')
    request = Request(
        base + command,
        data=data,
        method=method,
        headers={'Content-Type': 'application/json'},
    )
    try:
        with local_http.open(request, timeout=timeout) as response:
            return json.load(response)['value']
    except HTTPError as error:
        raw = error.read().decode('utf-8', errors='replace')
        try:
            parsed = json.loads(raw)
            value = parsed.get('value') if isinstance(parsed, dict) else None
            detail = value.get('message') if isinstance(value, dict) else None
            detail = detail or raw
        except json.JSONDecodeError:
            detail = raw or f'HTTP {error.code}'
        raise RuntimeError(
            f'Safari WebDriver {method} {command} failed (HTTP {error.code}): {detail}'
        ) from error


def stop_browser(browser):
    if browser.poll() is None:
        browser.terminate()
        try:
            browser.wait(timeout=5)
        except subprocess.TimeoutExpired:
            browser.kill()
            browser.wait()


def safari_result(executable, browser_url, results):
    status_timeout = read_timeout('SAFARI_STATUS_TIMEOUT_SECONDS', 20.0)
    session_timeout = read_timeout('SAFARI_SESSION_TIMEOUT_SECONDS', 90.0)
    request_timeout = read_timeout('SAFARI_REQUEST_TIMEOUT_SECONDS', 20.0)
    result_timeout = read_timeout('SAFARI_RESULT_TIMEOUT_SECONDS', 45.0)
    diag_env = os.environ.get('OPENFOOD_SAFARI_DIAGNOSTICS_DIR')
    diag_dir = Path(diag_env) if diag_env else None

    with socket.socket() as listener:
        listener.bind(('127.0.0.1', 0))
        port = listener.getsockname()[1]
    base = f'http://127.0.0.1:{port}'

    with TemporaryDirectory(ignore_cleanup_errors=True) as driver_dir:
        driver_log = Path(driver_dir) / 'safaridriver.log'
        with driver_log.open('wb') as log_stream:
            driver = subprocess.Popen(
                [executable, '-p', str(port)],
                stdout=log_stream,
                stderr=subprocess.STDOUT,
            )
            session = None
            phase = 'driver-startup'
            phase_start = time.monotonic()

            def close_session():
                nonlocal session
                if session is not None and driver.poll() is None:
                    active_session = session
                    session = None
                    try:
                        webdriver(base, active_session, 'DELETE', timeout=request_timeout)
                    except Exception as close_error:
                        sys.stderr.write(f'[safari] session cleanup warning: {close_error}\n')

            try:
                until = phase_start + status_timeout
                last_error = 'no /status response yet'
                while True:
                    rc = driver.poll()
                    if rc is not None:
                        raise RuntimeError(f'safaridriver exited early with status {rc}')
                    remaining = until - time.monotonic()
                    if remaining <= 0:
                        raise RuntimeError(
                            f'safaridriver /status not ready within {status_timeout:g}s '
                            f'(last error: {last_error}); verify Allow Remote Automation and a GUI/Aqua session'
                        )
                    try:
                        poll_timeout = min(5.0, max(0.2, remaining))
                        status = webdriver(base, '/status', timeout=poll_timeout)
                        if isinstance(status, dict) and status.get('ready'):
                            break
                        last_error = f'status={status!r}'
                    except (URLError, TimeoutError, OSError, RuntimeError) as error:
                        last_error = str(error)
                    time.sleep(0.1)

                phase = 'POST /session'
                phase_start = time.monotonic()
                result = webdriver(
                    base,
                    '/session',
                    'POST',
                    {'capabilities': {'alwaysMatch': {'browserName': 'safari'}}},
                    timeout=session_timeout,
                )
                session = '/session/' + result['sessionId']
                safari_version = result.get('capabilities', {}).get('browserVersion', 'unknown')
                print(f'Safari {safari_version}')

                phase = 'POST /session/url'
                phase_start = time.monotonic()
                webdriver(
                    base,
                    session + '/url',
                    'POST',
                    {'url': browser_url},
                    timeout=request_timeout,
                )

                phase = 'page-verification'
                phase_start = time.monotonic()
                try:
                    return results.get(timeout=result_timeout)
                except Empty as error:
                    raise RuntimeError(
                        f'Safari did not report a terminal OpenFood smoke result within {result_timeout:g}s'
                    ) from error
            except Exception as error:
                elapsed = time.monotonic() - phase_start
                close_session()
                stop_browser(driver)
                log_stream.flush()
                summary = record_diagnostics(diag_dir, phase, str(error), driver, driver_log, elapsed)
                raise SystemExit(summary.rstrip()) from error
            finally:
                try:
                    close_session()
                finally:
                    stop_browser(driver)


def run_browser(directory, executable, expected, engine):
    results = Queue()

    class BoundHandler(SmokeHandler):
        results_queue = results

    handler = partial(BoundHandler, directory=str(directory))
    with ThreadingHTTPServer(('127.0.0.1', 0), handler) as server, TemporaryDirectory(ignore_cleanup_errors=True) as profile:
        Thread(target=server.serve_forever, daemon=True).start()
        url = f'http://127.0.0.1:{server.server_port}/'
        if engine == 'safari':
            result = safari_result(executable, url, results)
        else:
            if engine == 'firefox':
                command = [executable, '--headless', '--no-remote', '--profile', profile, url]
            elif engine == 'chromium':
                command = [
                    executable,
                    '--headless',
                    '--disable-dev-shm-usage',
                    '--disable-background-networking',
                    '--disable-breakpad',
                    '--disable-crash-reporter',
                    f'--user-data-dir={profile}',
                    url,
                ]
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


def main(argv):
    if len(argv) == 2 and argv[0] == '--preflight':
        with TemporaryDirectory(ignore_cleanup_errors=True) as site:
            (Path(site) / 'index.html').write_text(PREFLIGHT_HTML, encoding='utf-8')
            run_browser(site, argv[1], PREFLIGHT_EXPECTED, 'safari')
        return
    if len(argv) != 4:
        raise SystemExit(
            'Usage: browser.py <directory> <executable> <expected> <chromium|firefox|safari>\n'
            '   or: browser.py --preflight <safaridriver>'
        )
    directory, executable, expected, engine = argv
    run_browser(directory, executable, expected, engine)


if __name__ == '__main__':
    main(sys.argv[1:])
