"""Deterministic local HTTP fixture server shared by every benchmark client."""

import argparse
import json
import time
from collections import Counter
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse


ROOT = Path(__file__).resolve().parent


class Handler(BaseHTTPRequestHandler):
    counts = Counter()

    def log_message(self, _format, *_args):
        return

    def send_body(self, status, body, content_type="application/json"):
        data = body.encode("utf-8") if isinstance(body, str) else body
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        try:
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def do_GET(self):
        parsed = urlparse(self.path)
        if parsed.path == "/__stats":
            return self.send_body(200, json.dumps(dict(self.counts)))
        if parsed.path not in {"/off", "/usda"}:
            return self.send_body(404, json.dumps({"error": "unknown fixture route"}))

        provider = parsed.path[1:]
        query = parse_qs(parsed.query).get("query", [""])[0]
        self.counts[f"{provider}:{query}"] += 1
        if query == "cancel":
            time.sleep(2)
        elif query == "timeout":
            time.sleep(0.2)
        if provider == "off" and query == "unavailable":
            return self.send_body(503, json.dumps({"error": "fixture unavailable"}))
        if provider == "off" and query == "malformed":
            return self.send_body(200, "{truncated")
        name = "off-apple.json" if provider == "off" else "usda-apple.json"
        return self.send_body(200, (ROOT / "fixtures" / name).read_bytes())


class FixtureServer(ThreadingHTTPServer):
    request_queue_size = 128


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=0)
    args = parser.parse_args()
    server = FixtureServer(("127.0.0.1", args.port), Handler)
    print(f"PORT={server.server_address[1]}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
