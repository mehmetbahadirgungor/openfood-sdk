import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest


RUNNER = Path(__file__).resolve().parents[1] / 'dart-packages/browser.py'
DRIVER = """#!/usr/bin/env python3
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import sys
import time
from urllib.request import Request, urlopen

mode = os.environ.get('MOCK_SAFARI_MODE', 'ok')
if mode == 'crash':
    sys.stderr.write('mock safaridriver fatal: Remote Automation disabled\\n')
    sys.stderr.flush()
    raise SystemExit(42)

class Driver(BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        sys.stderr.write(f'mock-driver: {format % args}\\n')
        sys.stderr.flush()

    def respond(self, value):
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.end_headers()
        self.wfile.write(json.dumps({'value': value}).encode())

    def do_GET(self):
        assert self.path == '/status'
        self.respond({'ready': True})

    def do_POST(self):
        data = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        if self.path == '/session':
            assert data['capabilities']['alwaysMatch']['browserName'] == 'safari'
            delay = float(os.environ.get('MOCK_SAFARI_SESSION_DELAY', '0'))
            if delay > 0:
                time.sleep(delay)
            self.respond({'sessionId': 'fixture', 'capabilities': {'browserVersion': '26.5'}})
        elif self.path == '/session/fixture/url':
            marker = os.environ.get('MOCK_SAFARI_MARKER', 'PASS Safari fixture').encode('utf-8')
            request = Request(data['url'] + 'verification', data=marker)
            with urlopen(request) as response:
                assert response.status == 204
            self.respond(None)
        else:
            self.send_error(404)

    def do_DELETE(self):
        assert self.path == '/session/fixture'
        Path(__file__).with_name('closed').touch()
        self.respond(None)

HTTPServer(('127.0.0.1', int(sys.argv[2])), Driver).serve_forever()
"""


class SafariRunnerTests(unittest.TestCase):
    def run_driver(self, args, extra_env=None, timeout=10):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            driver = work / 'safaridriver'
            driver.write_text(DRIVER, encoding='utf-8')
            driver.chmod(0o700)
            env = os.environ.copy()
            if extra_env:
                env.update(extra_env)
            cmd = [sys.executable, str(RUNNER), *(str(a).replace('{work}', str(work)).replace('{driver}', str(driver)) for a in args)]
            result = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, env=env)
            return result, (work / 'closed').is_file()

    def test_reads_result_and_closes_session(self):
        result, closed = self.run_driver(['{work}', '{driver}', 'PASS Safari fixture', 'safari'])
        self.assertTrue(closed, result.stderr)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), ['Safari 26.5', 'PASS Safari fixture'])

    def test_unexpected_result_fails_after_closing_session(self):
        result, closed = self.run_driver(['{work}', '{driver}', 'expected another marker', 'safari'])
        self.assertTrue(closed, result.stderr)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('PASS Safari fixture', result.stderr)

    def test_preflight_mode_verifies_session_navigation_and_cleanup(self):
        result, closed = self.run_driver(
            ['--preflight', '{driver}'],
            extra_env={'MOCK_SAFARI_MARKER': 'PASS Safari WebDriver preflight'},
        )
        self.assertTrue(closed, result.stderr)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), ['Safari 26.5', 'PASS Safari WebDriver preflight'])

    def test_separated_session_timeout_allows_slow_cold_start(self):
        result, closed = self.run_driver(
            ['--preflight', '{driver}'],
            extra_env={
                'MOCK_SAFARI_MARKER': 'PASS Safari WebDriver preflight',
                'MOCK_SAFARI_SESSION_DELAY': '0.8',
                'SAFARI_REQUEST_TIMEOUT_SECONDS': '0.4',
                'SAFARI_SESSION_TIMEOUT_SECONDS': '4.0',
            },
        )
        self.assertTrue(closed, result.stderr)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), ['Safari 26.5', 'PASS Safari WebDriver preflight'])

    def test_session_timeout_records_diagnostics_and_stops_driver(self):
        with tempfile.TemporaryDirectory() as diag_dir:
            start = time.monotonic()
            result, closed = self.run_driver(
                ['--preflight', '{driver}'],
                extra_env={
                    'MOCK_SAFARI_SESSION_DELAY': '4.0',
                    'SAFARI_SESSION_TIMEOUT_SECONDS': '0.5',
                    'OPENFOOD_SAFARI_DIAGNOSTICS_DIR': diag_dir,
                },
                timeout=10,
            )
            elapsed = time.monotonic() - start
            self.assertFalse(closed)
            self.assertNotEqual(result.returncode, 0)
            self.assertLess(elapsed, 6.0)
            self.assertIn('POST /session', result.stderr)
            failure_log = (Path(diag_dir) / 'safari-webdriver-failure.txt').read_text(encoding='utf-8')
            self.assertIn('POST /session', failure_log)
            self.assertTrue((Path(diag_dir) / 'safaridriver-output.log').is_file())

    def test_early_driver_crash_fails_fast_with_stderr_diagnostics(self):
        with tempfile.TemporaryDirectory() as diag_dir:
            start = time.monotonic()
            result, _ = self.run_driver(
                ['--preflight', '{driver}'],
                extra_env={
                    'MOCK_SAFARI_MODE': 'crash',
                    'SAFARI_STATUS_TIMEOUT_SECONDS': '15',
                    'OPENFOOD_SAFARI_DIAGNOSTICS_DIR': diag_dir,
                },
                timeout=10,
            )
            elapsed = time.monotonic() - start
            self.assertNotEqual(result.returncode, 0)
            self.assertLess(elapsed, 3.0)
            self.assertIn('exited early with status 42', result.stderr)
            self.assertIn('Remote Automation disabled', result.stderr)
            driver_log = (Path(diag_dir) / 'safaridriver-output.log').read_text(encoding='utf-8')
            self.assertIn('Remote Automation disabled', driver_log)

    def test_invalid_timeout_env_rejected(self):
        for bad_val in ('0', '-5', '999', 'abc'):
            result, _ = self.run_driver(
                ['--preflight', '{driver}'],
                extra_env={'SAFARI_SESSION_TIMEOUT_SECONDS': bad_val},
            )
            self.assertNotEqual(result.returncode, 0, bad_val)
            self.assertIn('Invalid SAFARI_SESSION_TIMEOUT_SECONDS', result.stderr)


if __name__ == '__main__':
    unittest.main()
