#!/usr/bin/env python3
"""Local ephemeral-TLS HTTPS fixture server for cross-language compatibility tests."""

from __future__ import annotations

import json
import os
import signal
import ssl
import subprocess
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[2]
FIXTURES = {
    "/off/api/v3.6/product/00036000291452": (ROOT / "tests/fixtures/off/product.json").read_bytes(),
    "/off/api/v3.6/product/0036000291452": (ROOT / "tests/fixtures/off/product.json").read_bytes(),
    "/off/search": (ROOT / "tests/fixtures/off/search.json").read_bytes(),
    "/usda/fdc/v1/food/90001": (ROOT / "tests/fixtures/usda/foundation-detail.json").read_bytes(),
    "/usda/fdc/v1/foods": (ROOT / "tests/fixtures/usda/batch.json").read_bytes(),
    "/usda/fdc/v1/foods/search": (ROOT / "tests/fixtures/usda/search-first.json").read_bytes(),
}


def generate_tls_cert(state_dir: Path) -> tuple[Path, Path, Path]:
    ca_key = state_dir / "ca-key.pem"
    ca_pem = state_dir / "ca.pem"
    cert_der = state_dir / "cert.der"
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
        "CN = OpenFood Compatibility Test CA\n"
        "[v3_ca]\n"
        "basicConstraints = critical,CA:TRUE\n"
        "keyUsage = critical,keyCertSign,cRLSign\n",
        encoding="ascii",
    )
    ext_cfg = state_dir / "server-ext.cnf"
    ext_cfg.write_text(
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
        ["openssl", "x509", "-in", str(ca_pem), "-outform", "der", "-out", str(cert_der)],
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
    return cert_pem, key_pem, cert_der


class CompatibilityHandler(BaseHTTPRequestHandler):
    def log_message(self, format: str, *args: object) -> None:
        return

    def _drain_body(self) -> None:
        length = int(self.headers.get("Content-Length", "0") or "0")
        if length > 0:
            self.rfile.read(length)

    def _respond(self, status: int, body: bytes, extra_headers: dict[str, str] | None = None) -> None:
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        if extra_headers:
            for k, v in extra_headers.items():
                self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def _handle(self) -> None:
        self._drain_body()
        route = urlsplit(self.path).path
        if route.startswith("/err-429/"):
            self._respond(429, b'{"error":"rate_limited"}', {"Retry-After": "5"})
            return
        if route.startswith("/err-503/"):
            self._respond(503, b'{"error":"unavailable"}')
            return
        if route.startswith("/err-parse/"):
            self._respond(200, b"{not-json")
            return
        payload = FIXTURES.get(route)
        if payload is not None:
            self._respond(200, payload)
            return
        self._respond(404, b'{"status":0,"result":{"id":"product_not_found"}}')

    def do_GET(self) -> None:
        self._handle()

    def do_POST(self) -> None:
        self._handle()


def main() -> int:
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} <state-dir>", file=sys.stderr)
        return 2
    state_dir = Path(sys.argv[1])
    state_dir.mkdir(parents=True, exist_ok=True)
    cert_pem, key_pem, _ = generate_tls_cert(state_dir)

    ThreadingHTTPServer.request_queue_size = 128
    server = ThreadingHTTPServer(("127.0.0.1", 0), CompatibilityHandler)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(certfile=str(cert_pem), keyfile=str(key_pem))
    server.socket = context.wrap_socket(server.socket, server_side=True)

    def handle_sigterm(_signum: int, _frame: object) -> None:
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, handle_sigterm)
    (state_dir / "port").write_bytes(f"{server.server_port}\n".encode("ascii"))
    try:
        server.serve_forever()
    except (KeyboardInterrupt, SystemExit):
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
