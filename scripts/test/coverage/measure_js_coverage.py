#!/usr/bin/env python3
"""Measure combined Node V8 + Chromium CDP line coverage for all 11 production JS files."""

import argparse
import base64
import json
import os
import pathlib
import queue
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

ROOT = pathlib.Path(__file__).resolve().parents[3]
MIN_JS_LINES = 80.0
TARGET_FILES = (
    "openfood/dist/client.js",
    "openfood/dist/config.js",
    "openfood/dist/host.js",
    "openfood/dist/models.js",
    "openfood/dist/models/wire.js",
    "openfood/node.mjs",
    "openfood/browser.mjs",
    "openfood-off/node.mjs",
    "openfood-off/browser.mjs",
    "openfood-usda/node.mjs",
    "openfood-usda/browser.mjs",
)


def resolve_executable(env_names: tuple[str, ...], candidates: tuple[str, ...], fallback: pathlib.Path | None, label: str) -> str:
    for env_name in env_names:
        val = os.environ.get(env_name)
        if val:
            resolved = shutil.which(val) if os.sep not in val else (val if os.access(val, os.X_OK) else None)
            if not resolved:
                raise SystemExit(f"{label} from {env_name}={val!r} is not executable.")
            return resolved
    for cmd in candidates:
        resolved = shutil.which(cmd)
        if resolved:
            return resolved
    if fallback is not None and fallback.is_file() and os.access(fallback, os.X_OK):
        return str(fallback)
    hint = f"Set {env_names[0]} or install {label} on PATH." if env_names else f"Install {label} on PATH."
    raise SystemExit(f"Missing prerequisite: {label}. {hint}")


def ws_connect(ws_url: str) -> socket.socket:
    assert ws_url.startswith("ws://")
    host_port, path = ws_url[5:].split("/", 1)
    host, port = host_port.split(":")
    sock = socket.create_connection((host, int(port)), timeout=20)
    key = base64.b64encode(os.urandom(16)).decode()
    req = (
        f"GET /{path} HTTP/1.1\r\n"
        f"Host: {host_port}\r\n"
        f"Upgrade: websocket\r\n"
        f"Connection: Upgrade\r\n"
        f"Sec-WebSocket-Key: {key}\r\n"
        f"Sec-WebSocket-Version: 13\r\n\r\n"
    )
    sock.sendall(req.encode())
    buf = b""
    while b"\r\n\r\n" not in buf:
        buf += sock.recv(4096)
    return sock


def ws_send(sock: socket.socket, text: str) -> None:
    payload = text.encode("utf-8")
    mask = os.urandom(4)
    header = bytearray([0x81])
    length = len(payload)
    if length < 126:
        header.append(0x80 | length)
    elif length < 65536:
        header.append(0x80 | 126)
        header.extend(struct.pack("!H", length))
    else:
        header.append(0x80 | 127)
        header.extend(struct.pack("!Q", length))
    header.extend(mask)
    masked = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
    sock.sendall(bytes(header) + masked)


def _recv_exact(sock: socket.socket, n: int) -> bytes:
    out = bytearray()
    while len(out) < n:
        chunk = sock.recv(n - len(out))
        if not chunk:
            raise EOFError("WebSocket closed")
        out.extend(chunk)
    return bytes(out)


def ws_recv_json(sock: socket.socket) -> dict:
    while True:
        b1, b2 = _recv_exact(sock, 2)
        opcode = b1 & 0x0F
        masked = b2 & 0x80
        length = b2 & 0x7F
        if length == 126:
            length = struct.unpack("!H", _recv_exact(sock, 2))[0]
        elif length == 127:
            length = struct.unpack("!Q", _recv_exact(sock, 8))[0]
        mask = _recv_exact(sock, 4) if masked else b""
        payload = _recv_exact(sock, length)
        if masked:
            payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        if opcode == 0x8:
            raise EOFError("WebSocket close frame")
        if opcode == 0x9:
            continue
        if opcode in (0x1, 0x0):
            return json.loads(payload.decode("utf-8"))


def cdp_call(sock: socket.socket, msg_id: int, method: str, params: dict | None = None) -> dict:
    ws_send(sock, json.dumps({"id": msg_id, "method": method, "params": params or {}}))
    while True:
        msg = ws_recv_json(sock)
        if msg.get("id") == msg_id:
            if "error" in msg:
                raise RuntimeError(f"CDP {method} failed: {msg['error']}")
            return msg.get("result", {})


def map_package_js_url(url: str) -> str | None:
    marker = "/node_modules/"
    if marker not in url:
        return None
    rel = url.split(marker, 1)[1].split("?", 1)[0].split("#", 1)[0]
    if "/wasm/" in rel or not (rel.endswith(".js") or rel.endswith(".mjs")):
        return None
    return rel


def collect_ranges(scripts: list[dict], url_mapper) -> dict[str, list[tuple[int, int, int]]]:
    by_file: dict[str, list[tuple[int, int, int]]] = {}
    for entry in scripts:
        rel = url_mapper(entry.get("url", ""))
        if not rel:
            continue
        ranges = by_file.setdefault(rel, [])
        for fn in entry.get("functions", []):
            for r in fn.get("ranges", []):
                ranges.append((r["startOffset"], r["endOffset"], r["count"]))
    return by_file


def line_coverage(source_text: str, ranges: list[tuple[int, int, int]]) -> tuple[int, int]:
    """Compute line hits from V8 nested byte ranges (innermost range wins)."""
    raw = source_text.encode("utf-8")
    n = len(raw)
    if n == 0:
        return 0, 0
    counts = [-1] * n
    for start, end, count in sorted(ranges, key=lambda x: (x[1] - x[0]), reverse=True):
        s = max(0, min(start, n))
        e = max(0, min(end, n))
        for i in range(s, e):
            counts[i] = count

    covered_lines = 0
    total_lines = 0
    offset = 0
    for line in source_text.splitlines(keepends=True):
        line_bytes = line.encode("utf-8")
        stripped = line.strip()
        line_len = len(line_bytes)
        if stripped and not stripped.startswith("//") and not stripped.startswith("/*") and not stripped.startswith("*"):
            leading_ws = len(line) - len(line.lstrip())
            start_b = offset + len(line[:leading_ws].encode("utf-8"))
            end_b = offset + len(line.rstrip().encode("utf-8"))
            line_counts = [counts[i] for i in range(start_b, min(end_b, n)) if counts[i] >= 0]
            if line_counts:
                total_lines += 1
                if any(c > 0 for c in line_counts):
                    covered_lines += 1
        offset += line_len
    return covered_lines, total_lines


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description=(
            "Measure combined Node V8 + Chromium CDP line coverage across all 11 production JS/MJS "
            "files in openfood, openfood-off, and openfood-usda (excluding generated /wasm/ glue)."
        ),
    )
    parser.add_argument(
        "--min-lines",
        type=float,
        default=MIN_JS_LINES,
        help=f"Minimum aggregate line coverage percentage required (default: {MIN_JS_LINES:.0f}%%).",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)

    tsc = resolve_executable(("TSC",), ("tsc",), None, "TypeScript compiler (tsc 5.9.3)")
    bindgen = resolve_executable(
        ("WASM_BINDGEN",),
        ("wasm-bindgen",),
        ROOT / "target/openfood-tools/wasm-bindgen-0.2.130/bin/wasm-bindgen",
        "wasm-bindgen (0.2.130)",
    )
    chromium = resolve_executable(
        ("CHROMIUM_BIN", "CHROMIUM", "CHROME"),
        ("chromium", "chromium-browser", "google-chrome", "google-chrome-stable"),
        None,
        "Chromium or Google Chrome browser",
    )
    node = resolve_executable((), ("node",), None, "Node.js")
    npm = resolve_executable((), ("npm",), None, "npm")
    resolve_executable((), ("cargo",), None, "Rust cargo toolchain")

    with tempfile.TemporaryDirectory() as tmp:
        work = pathlib.Path(tmp)
        js_dist = work / "js-pkg"
        env = os.environ.copy()
        env["TSC"] = tsc
        env["WASM_BINDGEN"] = bindgen
        subprocess.run(["bash", "scripts/package/javascript.sh", str(js_dist)], cwd=ROOT, env=env, check=True)

        consumer = work / "consumer"
        consumer.mkdir()
        archives = sorted(str(p) for p in js_dist.glob("*.tgz"))
        subprocess.run(
            [npm, "install", "--offline", "--ignore-scripts", "--no-fund", "--no-audit", *archives],
            cwd=consumer,
            check=True,
            stdout=subprocess.DEVNULL,
        )
        tests_dir = ROOT / "packages/javascript/openfood/tests"
        for f in ("browser.html", "browser-smoke.mjs", "installed.test.mjs", "installed-providers.mjs", "models.test.mjs"):
            dst = "index.html" if f == "browser.html" else f
            shutil.copy2(tests_dir / f, consumer / dst)
        shutil.copy2(ROOT / "tests/fixtures/off/product.json", consumer / "product.json")
        shutil.copy2(ROOT / "tests/fixtures/usda/foundation-detail.json", consumer / "foundation-detail.json")

        # 1. Node V8 coverage
        node_cov_dir = work / "node-cov"
        node_cov_dir.mkdir()
        node_env = os.environ.copy()
        node_env["NODE_V8_COVERAGE"] = str(node_cov_dir)
        subprocess.run([node, "--expose-gc", "--test", "installed.test.mjs"], cwd=consumer, env=node_env, check=True)
        subprocess.run([node, "installed-providers.mjs", "both"], cwd=consumer, env=node_env, check=True)
        models_env = node_env.copy()
        models_env["OPENFOOD_MODEL_MODULE"] = str(consumer / "node_modules/openfood/dist/models.js")
        subprocess.run([node, "--test", "packages/javascript/openfood/tests/models.test.mjs"], cwd=ROOT, env=models_env, check=True)

        merged_ranges: dict[str, list[tuple[int, int, int]]] = {}
        for cov_file in node_cov_dir.glob("coverage-*.json"):
            data = json.loads(cov_file.read_text(encoding="utf-8"))
            for rel, ranges in collect_ranges(data.get("result", []), map_package_js_url).items():
                merged_ranges.setdefault(rel, []).extend(ranges)

        # 2. Chromium CDP browser coverage
        results_q: queue.Queue[str] = queue.Queue()

        class SmokeHandler(SimpleHTTPRequestHandler):
            def log_message(self, format, *args):
                pass

            def do_POST(self):
                if self.path != "/verification":
                    self.send_error(404)
                    return
                size = int(self.headers.get("Content-Length", 0))
                body = self.rfile.read(size).decode("utf-8")
                self.send_response(204)
                self.end_headers()
                results_q.put(body)

        profile = work / "chrome-profile"
        profile.mkdir()
        handler = partial(SmokeHandler, directory=str(consumer))
        with ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
            threading.Thread(target=server.serve_forever, daemon=True).start()
            site_url = f"http://127.0.0.1:{server.server_port}/"
            chrome = subprocess.Popen(
                [
                    chromium,
                    "--headless",
                    "--no-sandbox",
                    "--disable-dev-shm-usage",
                    "--disable-background-networking",
                    "--remote-debugging-port=0",
                    f"--user-data-dir={profile}",
                    "about:blank",
                ],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.PIPE,
                text=True,
            )
            try:
                assert chrome.stderr is not None
                debug_port = None
                deadline = time.monotonic() + 15
                while time.monotonic() < deadline:
                    line = chrome.stderr.readline()
                    if not line and chrome.poll() is not None:
                        break
                    if "DevTools listening on ws://" in line:
                        ws_browser = line.strip().split("DevTools listening on ", 1)[1]
                        debug_port = int(ws_browser.split(":")[2].split("/")[0])
                        break
                assert debug_port is not None, "Chromium failed to open DevTools port"
                targets = json.loads(urllib.request.urlopen(f"http://127.0.0.1:{debug_port}/json/list").read().decode())
                page_ws = next(t["webSocketDebuggerUrl"] for t in targets if t["type"] == "page")
                sock = ws_connect(page_ws)
                try:
                    cdp_call(sock, 1, "Profiler.enable")
                    cdp_call(sock, 2, "Profiler.startPreciseCoverage", {"callCount": True, "detailed": True})
                    cdp_call(sock, 3, "Page.enable")
                    cdp_call(sock, 4, "Page.navigate", {"url": site_url})
                    smoke_res = results_q.get(timeout=30)
                    assert smoke_res == "PASS OpenFood JavaScript browser SDK", f"Browser smoke failed: {smoke_res}"
                    cov_res = cdp_call(sock, 5, "Profiler.takePreciseCoverage")
                    cdp_call(sock, 6, "Profiler.stopPreciseCoverage")
                finally:
                    sock.close()

                for rel, ranges in collect_ranges(cov_res.get("result", []), map_package_js_url).items():
                    merged_ranges.setdefault(rel, []).extend(ranges)
            finally:
                chrome.terminate()
                try:
                    chrome.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    chrome.kill()
                    chrome.wait()

        tot_cov = 0
        tot_lines = 0
        for rel in TARGET_FILES:
            src_path = consumer / "node_modules" / rel
            if not src_path.is_file():
                raise SystemExit(f"Expected packaged production JS file missing: {rel}")
            c, t = line_coverage(src_path.read_text(encoding="utf-8"), merged_ranges.get(rel, []))
            tot_cov += c
            tot_lines += t
            pct = (100.0 * c / t) if t else 0.0
            print(f"{rel:32s} {c:4d}/{t:4d} ({pct:6.2f}%)")
        agg = (100.0 * tot_cov / tot_lines) if tot_lines else 0.0
        print(f"{'AGGREGATE':32s} {tot_cov:4d}/{tot_lines:4d} ({agg:6.2f}%) [min {args.min_lines:.1f}%]")
        if tot_lines == 0 or agg < args.min_lines:
            print(
                f"FAIL: JavaScript production coverage {agg:.2f}% is below required {args.min_lines:.1f}%.",
                file=sys.stderr,
            )
            return 1
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
