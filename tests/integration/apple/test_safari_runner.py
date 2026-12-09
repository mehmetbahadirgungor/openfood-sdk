from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


RUNNER = Path(__file__).resolve().parents[1] / 'dart-packages/browser.py'
DRIVER = """#!/usr/bin/env python3
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import sys
from urllib.request import Request, urlopen

class Driver(BaseHTTPRequestHandler):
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
            self.respond({'sessionId': 'fixture', 'capabilities': {'browserVersion': '26.5'}})
        elif self.path == '/session/fixture/url':
            request = Request(data['url'] + 'verification', data=b'PASS Safari fixture')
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
    def exercise(self, expected):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            driver = work / 'safaridriver'
            driver.write_text(DRIVER, encoding='utf-8')
            driver.chmod(0o700)
            result = subprocess.run([sys.executable, RUNNER, work, driver, expected, 'safari'],
                                    capture_output=True, text=True, timeout=10)
            self.assertTrue((work / 'closed').is_file(), result.stderr)
            return result

    def test_reads_result_and_closes_session(self):
        result = self.exercise('PASS Safari fixture')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), ['Safari 26.5', 'PASS Safari fixture'])

    def test_unexpected_result_fails_after_closing_session(self):
        result = self.exercise('expected another marker')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('PASS Safari fixture', result.stderr)


if __name__ == '__main__':
    unittest.main()
