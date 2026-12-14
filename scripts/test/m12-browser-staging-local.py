#!/usr/bin/env python3
"""Local HTTPS browser staging verification harness (CORS/CSP/COOP/COEP + relays).

Validates the exact static site assembled by scripts/test/m12-browser-staging.sh
against local ephemeral-TLS HTTPS origins and strict-origin OFF/USDA relays in
real headless Chromium and Firefox without deploying public services or exposing
any credentials.
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import shutil
import socket
import ssl
import struct
import subprocess
import sys
import tempfile
from threading import Lock, Thread
import time
from http.server import BaseHTTPRequestHandler, SimpleHTTPRequestHandler, ThreadingHTTPServer
from urllib.error import HTTPError
from urllib.parse import urlsplit
from urllib.request import HTTPSHandler, ProxyHandler, Request, build_opener


ROOT = Path(__file__).resolve().parents[2]
SERVER_FIXTURES = {
    "/off/api/v3.6/product/00036000291452": (ROOT / "tests/fixtures/off/product.json").read_bytes(),
    "/off/api/v3.6/product/0036000291452": (ROOT / "tests/fixtures/off/product.json").read_bytes(),
    "/off/search": (ROOT / "tests/fixtures/off/search.json").read_bytes(),
    "/usda/fdc/v1/food/90001": (ROOT / "tests/fixtures/usda/foundation-detail.json").read_bytes(),
    "/usda/fdc/v1/foods/search": (ROOT / "tests/fixtures/usda/search-first.json").read_bytes(),
}
LOCAL_HTTP = build_opener(ProxyHandler({}))
SENTINEL_SECRET = "openfood-local-relay-only-secret-never-sent-to-browser"


def generate_tls_bundle(state_dir: Path) -> tuple[Path, Path, Path, str]:
    """Generate an ephemeral local CA and 127.0.0.1 server cert plus SPKI pin."""
    ca_key = state_dir / "ca-key.pem"
    ca_pem = state_dir / "ca.pem"
    key_pem = state_dir / "key.pem"
    csr_pem = state_dir / "server.csr"
    cert_pem = state_dir / "cert.pem"
    ca_cfg = state_dir / "ca.cnf"
    ca_cfg.write_text(
        "[req]\n"
        "distinguished_name = dn\n"
        "x509_extensions = v3_ca\n"
        "prompt = no\n"
        "[dn]\n"
        "CN = OpenFood M12 Local Staging Test CA\n"
        "[v3_ca]\n"
        "subjectKeyIdentifier = hash\n"
        "authorityKeyIdentifier = keyid:always,issuer\n"
        "basicConstraints = critical,CA:TRUE\n"
        "keyUsage = critical,keyCertSign,cRLSign\n",
        encoding="ascii",
    )
    ext_cfg = state_dir / "server-ext.cnf"
    ext_cfg.write_text(
        "subjectKeyIdentifier=hash\n"
        "authorityKeyIdentifier=keyid,issuer\n"
        "basicConstraints=critical,CA:FALSE\n"
        "keyUsage=critical,digitalSignature,keyEncipherment\n"
        "extendedKeyUsage=serverAuth\n"
        "subjectAltName=IP:127.0.0.1\n",
        encoding="ascii",
    )
    subprocess.run(
        [
            "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
            "-config", str(ca_cfg), "-extensions", "v3_ca",
            "-keyout", str(ca_key), "-out", str(ca_pem),
        ],
        check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    subprocess.run(
        [
            "openssl", "req", "-newkey", "rsa:2048", "-nodes",
            "-subj", "/CN=127.0.0.1",
            "-keyout", str(key_pem), "-out", str(csr_pem),
        ],
        check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    subprocess.run(
        [
            "openssl", "x509", "-req", "-in", str(csr_pem),
            "-CA", str(ca_pem), "-CAkey", str(ca_key), "-CAcreateserial",
            "-days", "1", "-extfile", str(ext_cfg), "-out", str(cert_pem),
        ],
        check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    pubkey = subprocess.check_output(
        ["openssl", "x509", "-in", str(cert_pem), "-pubkey", "-noout"],
        stderr=subprocess.DEVNULL,
    )
    spki_der = subprocess.check_output(
        ["openssl", "pkey", "-pubin", "-outform", "der"],
        input=pubkey,
        stderr=subprocess.DEVNULL,
    )
    spki_pin = base64.b64encode(hashlib.sha256(spki_der).digest()).decode("ascii")
    return ca_pem, cert_pem, key_pem, spki_pin


def wrap_https(server: ThreadingHTTPServer, cert_pem: Path, key_pem: Path) -> ThreadingHTTPServer:
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(certfile=str(cert_pem), keyfile=str(key_pem))
    server.socket = ctx.wrap_socket(server.socket, server_side=True)
    return server


def start_relay_server(cert_pem: Path, key_pem: Path, allowed_origin: str):
    """Strict exact-origin HTTPS OFF staging relay & consumer-operated USDA proxy."""
    audit_lock = Lock()
    audit_log: list[dict[str, object]] = []

    class RelayHandler(BaseHTTPRequestHandler):
        def handle(self) -> None:
            try:
                super().handle()
            except (BrokenPipeError, ConnectionResetError, ssl.SSLError):
                return

        def log_message(self, format: str, *args: object) -> None:
            return

        def _drain_body(self) -> bytes:
            length = int(self.headers.get("Content-Length", "0") or "0")
            return self.rfile.read(length) if length > 0 else b""

        def _check_no_browser_secrets(self, body: bytes) -> None:
            raw_headers = {k.lower(): v for k, v in self.headers.items()}
            for forbidden in ("x-api-key", "authorization"):
                if forbidden in raw_headers:
                    raise ValueError(f"Browser leaked forbidden header: {forbidden}")
            lower_path = self.path.lower()
            if "api_key=" in lower_path or SENTINEL_SECRET in lower_path or SENTINEL_SECRET.encode() in body:
                raise ValueError("Browser leaked credential in URL or body")

        def _record(self, method: str, status: int, origin: str | None, cors_granted: bool) -> None:
            with audit_lock:
                audit_log.append({
                    "method": method,
                    "path": urlsplit(self.path).path,
                    "origin": origin,
                    "acrh": self.headers.get("Access-Control-Request-Headers"),
                    "status": status,
                    "cors_granted": cors_granted,
                })

        def do_OPTIONS(self) -> None:
            self._drain_body()
            origin = self.headers.get("Origin")
            if origin == allowed_origin:
                self.send_response(204)
                self.send_header("Access-Control-Allow-Origin", allowed_origin)
                self.send_header("Vary", "Origin")
                self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
                self.send_header("Access-Control-Allow-Headers", "Accept, Content-Type, User-Agent")
                self.send_header("Cross-Origin-Resource-Policy", "cross-origin")
                self.end_headers()
                self._record("OPTIONS", 204, origin, True)
            else:
                self.send_response(403)
                self.send_header("Vary", "Origin")
                self.send_header("Content-Type", "application/json")
                payload = b'{"error":"origin_not_allowed"}'
                self.send_header("Content-Length", str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)
                self._record("OPTIONS", 403, origin, False)

        def _handle(self, method: str) -> None:
            body = self._drain_body()
            origin = self.headers.get("Origin")
            try:
                self._check_no_browser_secrets(body)
            except ValueError as err:
                payload = json.dumps({"error": str(err)}).encode("utf-8")
                self.send_response(400)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)
                self._record(method, 400, origin, False)
                return

            if origin != allowed_origin:
                payload = b'{"error":"origin_not_allowed"}'
                self.send_response(403)
                self.send_header("Vary", "Origin")
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)
                self._record(method, 403, origin, False)
                return

            route = urlsplit(self.path).path
            payload = SERVER_FIXTURES.get(route)
            if payload is None:
                payload = b'{"error":"route_not_allowed"}'
                self.send_response(404)
                self.send_header("Access-Control-Allow-Origin", allowed_origin)
                self.send_header("Vary", "Origin")
                self.send_header("Cross-Origin-Resource-Policy", "cross-origin")
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)
                self._record(method, 404, origin, True)
                return

            # Honor requested page_size on OFF search just like live Search-a-licious.
            if route == "/off/search" and body:
                try:
                    req_json = json.loads(body.decode("utf-8"))
                    page_size = int(req_json.get("page_size", 0))
                    if page_size > 0:
                        doc = json.loads(payload.decode("utf-8"))
                        doc["page_size"] = page_size
                        doc["hits"] = doc["hits"][:page_size]
                        payload = json.dumps(doc).encode("utf-8")
                except (ValueError, KeyError, TypeError):
                    pass

            # Server-side relay injects upstream USDA key / OFF User-Agent internally;
            # never echoed back to the browser.
            _upstream_headers = (
                {"X-Api-Key": SENTINEL_SECRET}
                if route.startswith("/usda/")
                else {"User-Agent": "OpenFood M12 Local Staging Relay/0.1"}
            )
            assert _upstream_headers
            self.send_response(200)
            self.send_header("Access-Control-Allow-Origin", allowed_origin)
            self.send_header("Vary", "Origin")
            self.send_header("Cross-Origin-Resource-Policy", "cross-origin")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
            self._record(method, 200, origin, True)

        def do_GET(self) -> None:
            self._handle("GET")

        def do_POST(self) -> None:
            self._handle("POST")

    server = wrap_https(ThreadingHTTPServer(("127.0.0.1", 0), RelayHandler), cert_pem, key_pem)
    Thread(target=server.serve_forever, daemon=True).start()
    return server, audit_log


class SimpleWebSocket:
    """Minimal RFC 6455 client for local loopback CDP / WebDriver BiDi."""

    def __init__(self, host: str, port: int, path: str, timeout: float = 15.0):
        self.sock = socket.create_connection((host, port), timeout=timeout)
        self.sock.settimeout(timeout)
        key = base64.b64encode(os.urandom(16)).decode("ascii")
        req = (
            f"GET {path} HTTP/1.1\r\n"
            f"Host: {host}:{port}\r\n"
            "Upgrade: websocket\r\n"
            "Connection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {key}\r\n"
            "Sec-WebSocket-Version: 13\r\n\r\n"
        )
        self.sock.sendall(req.encode("ascii"))
        buf = b""
        while b"\r\n\r\n" not in buf:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise RuntimeError("WebSocket handshake closed early")
            buf += chunk
        header, rest = buf.split(b"\r\n\r\n", 1)
        if b" 101 " not in header.splitlines()[0]:
            raise RuntimeError(f"WebSocket upgrade rejected: {header.splitlines()[0]!r}")
        self._buf = bytearray(rest)

    def _read_exact(self, n: int) -> bytes:
        while len(self._buf) < n:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise RuntimeError("WebSocket closed while reading frame")
            self._buf.extend(chunk)
        out = bytes(self._buf[:n])
        del self._buf[:n]
        return out

    def send_json(self, payload: dict) -> None:
        data = json.dumps(payload).encode("utf-8")
        mask = os.urandom(4)
        header = bytearray([0x81])
        length = len(data)
        if length < 126:
            header.append(0x80 | length)
        elif length < 65536:
            header.append(0x80 | 126)
            header.extend(struct.pack("!H", length))
        else:
            header.append(0x80 | 127)
            header.extend(struct.pack("!Q", length))
        header.extend(mask)
        masked = bytes(b ^ mask[i % 4] for i, b in enumerate(data))
        self.sock.sendall(bytes(header) + masked)

    def recv_json(self) -> dict:
        while True:
            b1, b2 = self._read_exact(2)
            opcode = b1 & 0x0F
            masked = bool(b2 & 0x80)
            length = b2 & 0x7F
            if length == 126:
                length = struct.unpack("!H", self._read_exact(2))[0]
            elif length == 127:
                length = struct.unpack("!Q", self._read_exact(8))[0]
            mask = self._read_exact(4) if masked else b""
            payload = self._read_exact(length)
            if masked:
                payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
            if opcode == 0x8:
                raise RuntimeError("WebSocket closed by browser")
            if opcode == 0x9:  # ping -> pong
                self.sock.sendall(bytes([0x8A, 0x80]) + os.urandom(4))
                continue
            if opcode == 0x1:
                return json.loads(payload.decode("utf-8"))

    def close(self) -> None:
        try:
            self.sock.close()
        except OSError:
            pass


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def stop_proc(proc: subprocess.Popen) -> None:
    if proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()


def run_chromium_check(url: str, spki_pin: str, expect_pass: bool) -> dict[str, object]:
    debug_port = free_port()
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as profile:
        cmd = [
            os.environ.get("CHROMIUM_BIN", "chromium"),
            "--headless=new",
            "--disable-gpu",
            "--disable-dev-shm-usage",
            "--no-first-run",
            f"--user-data-dir={profile}",
            f"--remote-debugging-port={debug_port}",
            f"--ignore-certificate-errors-spki-list={spki_pin}",
            "about:blank",
        ]
        proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        ws = None
        try:
            ws_url = None
            browser_version = "unknown"
            deadline = time.monotonic() + 15
            while time.monotonic() < deadline:
                try:
                    with LOCAL_HTTP.open(f"http://127.0.0.1:{debug_port}/json/version", timeout=1) as r:
                        browser_version = json.load(r).get("Browser", "unknown")
                    with LOCAL_HTTP.open(f"http://127.0.0.1:{debug_port}/json/list", timeout=1) as r:
                        pages = [t for t in json.load(r) if t.get("type") == "page" and t.get("webSocketDebuggerUrl")]
                        if pages:
                            ws_url = pages[0]["webSocketDebuggerUrl"]
                            break
                except Exception:
                    time.sleep(0.1)
            if not ws_url:
                raise RuntimeError("Chromium DevTools target did not appear")

            parsed = urlsplit(ws_url)
            ws = SimpleWebSocket(parsed.hostname, parsed.port, parsed.path, timeout=45.0)
            msg_id = 0

            def cdp(method: str, params: dict | None = None) -> dict:
                nonlocal msg_id
                msg_id += 1
                ws.send_json({"id": msg_id, "method": method, "params": params or {}})
                while True:
                    resp = ws.recv_json()
                    if resp.get("id") == msg_id:
                        if "error" in resp:
                            raise RuntimeError(f"CDP {method} failed: {resp['error']}")
                        return resp.get("result", {})

            cdp("Page.enable")
            cdp("Runtime.enable")
            cdp("Page.navigate", {"url": url})
            time.sleep(1.0)

            def eval_js(expr: str):
                res = cdp("Runtime.evaluate", {"expression": expr, "awaitPromise": True, "returnByValue": True})
                if "exceptionDetails" in res:
                    raise RuntimeError(f"JS exception: {res['exceptionDetails']}")
                return res.get("result", {}).get("value")

            # Attach CSP violation listener and click #run
            eval_js("""(() => {
                window.__cspViolations = [];
                document.addEventListener('securitypolicyviolation', (e) => {
                    window.__cspViolations.push(e.violatedDirective + ':' + e.blockedURI);
                });
                const btn = document.getElementById('run');
                if (!btn) throw new Error('Missing #run button');
                btn.click();
                return true;
            })()""")

            state = None
            poll_until = time.monotonic() + 45.0
            while time.monotonic() < poll_until:
                state = eval_js("""({
                    origin: window.location.origin,
                    crossOriginIsolated: window.crossOriginIsolated,
                    js: document.getElementById('js')?.textContent || '',
                    dart: document.getElementById('dart')?.textContent || '',
                    cspViolations: window.__cspViolations || [],
                })""")
                if state["js"] != "JavaScript checks pending" and state["dart"] != "Dart checks pending":
                    break
                time.sleep(0.25)

            assert state is not None
            assert state["crossOriginIsolated"] is True, f"Chromium crossOriginIsolated false: {state}"
            assert state["cspViolations"] == [], f"Chromium CSP violations: {state['cspViolations']}"
            if expect_pass:
                assert state["js"] == "PASS JavaScript staging lookup and search", f"Chromium JS failed: {state}"
                assert state["dart"] == "PASS Dart staging lookup and search", f"Chromium Dart failed: {state}"
            else:
                assert state["js"].startswith("FAIL "), f"Chromium second-origin JS unexpectedly passed: {state}"
                assert state["dart"].startswith("FAIL "), f"Chromium second-origin Dart unexpectedly passed: {state}"
            return {"browser": browser_version, **state}
        finally:
            if ws:
                ws.close()
            stop_proc(proc)


def run_firefox_check(url: str, ca_pem: Path, expect_pass: bool) -> dict[str, object]:
    debug_port = free_port()
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as profile:
        # Install ephemeral local CA into temporary Firefox NSS profile only.
        subprocess.run(
            ["certutil", "-N", "--empty-password", "-d", f"sql:{profile}"],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        subprocess.run(
            ["certutil", "-A", "-n", "OpenFood M12 Local Staging Test CA", "-t", "C,,", "-i", str(ca_pem), "-d", f"sql:{profile}"],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        cmd = [
            os.environ.get("FIREFOX_BIN", "firefox"),
            "--headless",
            "--no-remote",
            "--profile", profile,
            f"--remote-debugging-port={debug_port}",
            "about:blank",
        ]
        proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        ws = None
        try:
            deadline = time.monotonic() + 20
            while time.monotonic() < deadline:
                try:
                    ws = SimpleWebSocket("127.0.0.1", debug_port, "/session", timeout=45.0)
                    break
                except Exception:
                    time.sleep(0.15)
            if ws is None:
                raise RuntimeError("Firefox WebDriver BiDi socket did not open")

            msg_id = 0

            def bidi(method: str, params: dict | None = None) -> dict:
                nonlocal msg_id
                msg_id += 1
                ws.send_json({"id": msg_id, "method": method, "params": params or {}})
                while True:
                    resp = ws.recv_json()
                    if resp.get("id") == msg_id:
                        if resp.get("type") == "error":
                            raise RuntimeError(f"BiDi {method} failed: {resp}")
                        return resp.get("result", {})

            sess = bidi("session.new", {"capabilities": {}})
            caps = sess.get("capabilities", {})
            browser_version = f"{caps.get('browserName', 'firefox')}/{caps.get('browserVersion', 'unknown')}"
            tree = bidi("browsingContext.getTree")
            ctx = tree["contexts"][0]["context"]
            bidi("browsingContext.navigate", {"context": ctx, "url": url, "wait": "complete"})

            def eval_js(expr: str):
                res = bidi("script.evaluate", {
                    "expression": f"JSON.stringify({expr})",
                    "target": {"context": ctx},
                    "awaitPromise": True,
                })
                if res.get("type") != "success":
                    raise RuntimeError(f"Firefox script error: {res}")
                return json.loads(res["result"]["value"])

            eval_js("""(() => {
                window.__cspViolations = [];
                document.addEventListener('securitypolicyviolation', (e) => {
                    window.__cspViolations.push(e.violatedDirective + ':' + e.blockedURI);
                });
                const btn = document.getElementById('run');
                if (!btn) throw new Error('Missing #run button');
                btn.click();
                return true;
            })()""")

            state = None
            poll_until = time.monotonic() + 45.0
            while time.monotonic() < poll_until:
                state = eval_js("""({
                    origin: window.location.origin,
                    crossOriginIsolated: window.crossOriginIsolated,
                    js: document.getElementById('js')?.textContent || '',
                    dart: document.getElementById('dart')?.textContent || '',
                    cspViolations: window.__cspViolations || [],
                })""")
                if state["js"] != "JavaScript checks pending" and state["dart"] != "Dart checks pending":
                    break
                time.sleep(0.25)

            assert state is not None
            assert state["crossOriginIsolated"] is True, f"Firefox crossOriginIsolated false: {state}"
            assert state["cspViolations"] == [], f"Firefox CSP violations: {state['cspViolations']}"
            if expect_pass:
                assert state["js"] == "PASS JavaScript staging lookup and search", f"Firefox JS failed: {state}"
                assert state["dart"] == "PASS Dart staging lookup and search", f"Firefox Dart failed: {state}"
            else:
                assert state["js"].startswith("FAIL "), f"Firefox second-origin JS unexpectedly passed: {state}"
                assert state["dart"].startswith("FAIL "), f"Firefox second-origin Dart unexpectedly passed: {state}"
            return {"browser": browser_version, **state}
        finally:
            if ws:
                try:
                    ws.send_json({"id": 9999, "method": "session.end", "params": {}})
                except Exception:
                    pass
                ws.close()
            stop_proc(proc)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dart_archives", type=Path)
    parser.add_argument("npm_archives", type=Path)
    parser.add_argument("--report", type=Path, default=None)
    args = parser.parse_args()

    # 1. Verify settings validation regressions first.
    subprocess.run(
        ["node", "--test", str(ROOT / "tests/integration/browser-staging/settings.test.mjs")],
        check=True,
    )

    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as work_str:
        work = Path(work_str)
        site_dir = work / "site"
        tls_dir = work / "tls"
        tls_dir.mkdir()

        # 2. Assemble the real static staging site from verified Dart + npm archives.
        assemble = subprocess.run(
            ["bash", str(ROOT / "scripts/test/m12-browser-staging.sh"),
             str(args.dart_archives), str(args.npm_archives), str(site_dir)],
            capture_output=True, text=True, check=True,
        )
        hash_line = next(
            (line for line in assemble.stdout.splitlines() if line.startswith("CSP import-map hash: ")),
            None,
        )
        if not hash_line:
            raise SystemExit(f"Missing emitted CSP import-map hash: {assemble.stdout}")
        importmap_hash = hash_line.split("CSP import-map hash: ", 1)[1].strip()

        # Verify no sentinel secret appears anywhere in the assembled static bundle.
        for file_path in site_dir.rglob("*"):
            if file_path.is_file() and SENTINEL_SECRET.encode() in file_path.read_bytes():
                raise SystemExit(f"Unexpected secret found in staged bundle: {file_path}")

        ca_pem, cert_pem, key_pem, spki_pin = generate_tls_bundle(tls_dir)

        relay_server = None
        site_a = None
        site_b = None
        try:
            # Bind Site A and Site B with dynamic CSP referencing relay port.
            csp_holder = [""]

            class DynamicSiteHandler(SimpleHTTPRequestHandler):
                extensions_map = {
                    **SimpleHTTPRequestHandler.extensions_map,
                    ".mjs": "text/javascript; charset=utf-8",
                    ".js": "text/javascript; charset=utf-8",
                    ".wasm": "application/wasm",
                    ".json": "application/json; charset=utf-8",
                    ".html": "text/html; charset=utf-8",
                }

                def __init__(self, *hargs, **hkwargs):
                    super().__init__(*hargs, directory=str(site_dir), **hkwargs)

                def handle(self) -> None:
                    try:
                        super().handle()
                    except (BrokenPipeError, ConnectionResetError, ssl.SSLError):
                        return

                def log_message(self, format: str, *hargs: object) -> None:
                    return

                def end_headers(self) -> None:
                    self.send_header("Content-Security-Policy", csp_holder[0])
                    self.send_header("Cross-Origin-Opener-Policy", "same-origin")
                    self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
                    self.send_header("Cross-Origin-Resource-Policy", "same-origin")
                    self.send_header("X-Content-Type-Options", "nosniff")
                    super().end_headers()

            site_a = wrap_https(ThreadingHTTPServer(("127.0.0.1", 0), DynamicSiteHandler), cert_pem, key_pem)
            site_b = wrap_https(ThreadingHTTPServer(("127.0.0.1", 0), DynamicSiteHandler), cert_pem, key_pem)
            origin_a = f"https://127.0.0.1:{site_a.server_port}"
            origin_b = f"https://127.0.0.1:{site_b.server_port}"

            relay_server, audit_log = start_relay_server(cert_pem, key_pem, origin_a)
            relay_origin = f"https://127.0.0.1:{relay_server.server_port}"
            csp_holder[0] = (
                f"default-src 'none'; "
                f"script-src 'self' 'wasm-unsafe-eval' {importmap_hash}; "
                f"connect-src 'self' {relay_origin}; "
                f"style-src 'self'; base-uri 'none'; frame-ancestors 'none'"
            )
            Thread(target=site_a.serve_forever, daemon=True).start()
            Thread(target=site_b.serve_forever, daemon=True).start()

            # Write credential-free staging-settings.json pointing at local HTTPS relays.
            (site_dir / "staging-settings.json").write_text(json.dumps({
                "offProductBase": f"{relay_origin}/off",
                "offSearchBase": f"{relay_origin}/off",
                "usdaProxyBase": f"{relay_origin}/usda/fdc/v1",
                "offBarcode": "0036000291452",
                "usdaFoodId": "90001",
                "offQuery": "oats",
                "usdaQuery": "oats",
                "offAppId": "OpenFood M12 local staging check",
            }, indent=2) + "\n", encoding="utf-8")

            # Verify HTTP MIME & security headers directly over TLS.
            client_ctx = ssl.create_default_context(cafile=str(ca_pem))
            tls_opener = build_opener(ProxyHandler({}), HTTPSHandler(context=client_ctx))
            with tls_opener.open(f"{origin_a}/pkg/openfood_dart_bridge_bg.wasm", timeout=5) as r:
                assert r.headers.get("Content-Type") == "application/wasm", r.headers.get("Content-Type")
                assert r.headers.get("Cross-Origin-Opener-Policy") == "same-origin"
                assert r.headers.get("Cross-Origin-Embedder-Policy") == "require-corp"
                assert r.headers.get("Cross-Origin-Resource-Policy") == "same-origin"
                assert importmap_hash in r.headers.get("Content-Security-Policy", "")
                assert r.read(4) == b"\x00asm"

            # Verify direct second-origin CORS refusal at HTTP level (no permissive ACAO).
            req_b = Request(f"{relay_origin}/usda/fdc/v1/food/90001", headers={"Origin": origin_b})
            try:
                tls_opener.open(req_b, timeout=5)
                raise SystemExit("Relay unexpectedly returned 200 to excluded origin")
            except HTTPError as err:
                assert err.code == 403, f"Expected 403 for excluded origin, got {err.code}"
                assert err.headers.get("Access-Control-Allow-Origin") is None, "Permissive ACAO leaked on 403"
                assert err.headers.get("Vary") == "Origin"

            try:
                results = {
                    "csp_importmap_hash": importmap_hash,
                    "origin_a": origin_a,
                    "origin_b": origin_b,
                    "relay_origin": relay_origin,
                    "chromium_allowed": run_chromium_check(f"{origin_a}/", spki_pin, expect_pass=True),
                    "chromium_excluded": run_chromium_check(f"{origin_b}/", spki_pin, expect_pass=False),
                    "firefox_allowed": run_firefox_check(f"{origin_a}/", ca_pem, expect_pass=True),
                    "firefox_excluded": run_firefox_check(f"{origin_b}/", ca_pem, expect_pass=False),
                    "relay_requests_total": len(audit_log),
                    "relay_allowed_200": sum(1 for e in audit_log if e["origin"] == origin_a and e["status"] == 200),
                    "relay_excluded_403": sum(1 for e in audit_log if e["origin"] == origin_b and e["status"] == 403 and not e["cors_granted"]),
                    "relay_secret_leaks": sum(1 for e in audit_log if e["status"] == 400),
                }
            except Exception:
                print("Relay audit log on failure:", json.dumps(audit_log, indent=2), file=sys.stderr)
                raise
            assert results["relay_allowed_200"] >= 16, f"Expected >=16 allowed relay requests (4 ops x 2 SDKs x 2 browsers), got {results}"
            assert results["relay_excluded_403"] >= 8, f"Expected >=8 excluded-origin 403 rejections, got {results}"
            assert results["relay_secret_leaks"] == 0, f"Detected browser secret leaks: {results}"

            report_json = json.dumps(results, indent=2) + "\n"
            if args.report:
                args.report.parent.mkdir(parents=True, exist_ok=True)
                args.report.write_text(report_json, encoding="utf-8")
            print(report_json)
            print("PASS local HTTPS browser staging validation (Chromium + Firefox, COOP/COEP/CSP/CORS/second-origin refusal)")
            return 0
        finally:
            for srv in (site_a, site_b, relay_server):
                if srv is not None:
                    srv.shutdown()
                    srv.server_close()


if __name__ == "__main__":
    raise SystemExit(main())
