#!/usr/bin/env python3
"""Measure combined Node V8 + Chromium CDP line coverage for production JS files."""

import base64
import errno
import json
import os
import pathlib
import queue
import shutil
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
from contextlib import contextmanager, suppress
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

ROOT = pathlib.Path(__file__).resolve().parents[3]
MIN_JS_LINES = 80.0
PACKAGE_NAMES = ("openfood", "openfood-off", "openfood-usda")


def expected_files(source: pathlib.Path) -> set[str]:
    inventory = set()
    for name in PACKAGE_NAMES:
        package = source / name
        for module in (package / "src").rglob("*.ts"):
            if not module.name.endswith(".d.ts"):
                relative = module.relative_to(package / "src").with_suffix(".js")
                inventory.add(f"{name}/dist/{relative.as_posix()}")
        for module in package.glob("*.mjs"):
            inventory.add(f"{name}/{module.name}")
    return inventory


def installed_files(node_modules: pathlib.Path) -> set[str]:
    return {
        path.relative_to(node_modules).as_posix()
        for name in PACKAGE_NAMES
        for path in (node_modules / name).rglob("*")
        if path.is_file() and path.suffix in {".js", ".mjs"}
        and path.relative_to(node_modules / name).parts[0] != "wasm"
    }


def verify_files(node_modules: pathlib.Path, source: pathlib.Path) -> set[str]:
    expected = expected_files(source)
    actual = installed_files(node_modules)
    if not expected or expected != actual:
        raise ValueError(f"Installed JavaScript inventory differs from source: missing={sorted(expected - actual)}, unexpected={sorted(actual - expected)}")
    return expected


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
        chunk = sock.recv(4096)
        if not chunk:
            raise EOFError("Chromium closed the DevTools WebSocket handshake")
        buf += chunk
    if not buf.startswith(b"HTTP/1.1 101 "):
        raise RuntimeError("Chromium rejected the DevTools WebSocket connection")
    return sock


def ws_send(sock: socket.socket, payload: bytes, opcode: int = 0x1) -> None:
    mask = os.urandom(4)
    header = bytearray([0x80 | opcode])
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
    message = bytearray()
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
            ws_send(sock, payload, opcode=0xA)
            continue
        if opcode in (0x1, 0x0):
            message.extend(payload)
            if b1 & 0x80:
                return json.loads(message)


def cdp_call(sock: socket.socket, msg_id: int, method: str, params: dict | None = None) -> dict:
    ws_send(sock, json.dumps({"id": msg_id, "method": method, "params": params or {}}).encode("utf-8"))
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


def collect_ranges(scripts: list[dict], url_mapper, by_file: dict) -> None:
    for entry in scripts:
        rel = url_mapper(entry.get("url", ""))
        if not rel:
            continue
        ranges = [
            (r["startOffset"], r["endOffset"], r["count"])
            for fn in entry.get("functions", []) for r in fn.get("ranges", [])
        ]
        by_file.setdefault(rel, []).append(ranges)


def utf16_length(text: str) -> int:
    return len(text.encode("utf-16-le")) // 2


def line_coverage(source_text: str, traces: list[list[tuple[int, int, int]]]) -> tuple[int, int]:
    """Apply nested V8 ranges per trace, then union mapped positions and hits."""
    length = utf16_length(source_text)
    counts = bytearray(length)
    for ranges in traces:
        trace = bytearray(length)
        for start, end, count in sorted(ranges, key=lambda item: item[1] - item[0], reverse=True):
            if not 0 <= start <= end <= length:
                raise ValueError(f"V8 range {start}..{end} exceeds source length {length}")
            trace[start:end] = bytes([2 if count > 0 else 1]) * (end - start)
        for pos, count in enumerate(trace):
            counts[pos] = max(counts[pos], count)

    covered_lines = 0
    total_lines = 0
    offset = 0
    for line in source_text.splitlines(keepends=True):
        stripped = line.strip()
        if stripped and not stripped.startswith(("//", "/*", "*")):
            start = offset + utf16_length(line) - utf16_length(line.lstrip())
            end = offset + utf16_length(line.rstrip())
            line_counts = counts[start:end]
            if any(line_counts):
                total_lines += 1
                if 2 in line_counts:
                    covered_lines += 1
        offset += utf16_length(line)
    return covered_lines, total_lines


def required_line_coverage(source: pathlib.Path, traces: list[list[tuple[int, int, int]]]) -> tuple[int, int]:
    with source.open(encoding="utf-8", newline="") as script:
        covered, total = line_coverage(script.read(), traces)
    if not total:
        raise ValueError(f"No executable JavaScript coverage data for required production file: {source}")
    return covered, total


@contextmanager
def browser_profile():
    # Linux Chromium's profile socket needs a short path even with a long build TMPDIR.
    profile = pathlib.Path(tempfile.mkdtemp(dir="/tmp", prefix="openfood-chrome-"))
    try:
        yield profile
    finally:
        # A Chromium helper may finish writing while the profile is being removed.
        for delay in (0.05, 0.1, 0.2, 0.4):
            try:
                shutil.rmtree(profile)
                break
            except OSError as error:
                if error.errno != errno.ENOTEMPTY:
                    raise
                time.sleep(delay)
        else:
            shutil.rmtree(profile)


def run_browser(site: pathlib.Path, chromium: str, expected: str = "PASS OpenFood JavaScript browser SDK",
                wasm_modules: dict[str, str] | None = None, output: pathlib.Path | None = None) -> list[dict]:
    """Run a local browser fixture and collect CDP data and optional raw Wasm profiles."""
    results: queue.Queue[str] = queue.Queue()
    module_paths = wasm_modules or {}

    class SmokeHandler(SimpleHTTPRequestHandler):
        def log_message(self, format, *args):
            pass

        def do_POST(self):
            size = int(self.headers.get("Content-Length", "0"))
            if self.path == "/verification" and 0 < size < 1_000_000:
                results.put(self.rfile.read(size).decode("utf-8"))
            elif output is not None and self.path.startswith("/profile/") and 0 < size < 64_000_000:
                name = self.path.removeprefix("/profile/")
                if name not in module_paths:
                    self.send_error(404)
                    return
                (output / f"{name}.profraw").write_bytes(self.rfile.read(size))
            else:
                self.send_error(404)
                return
            self.send_response(204)
            self.end_headers()

    handler = partial(SmokeHandler, directory=str(site))
    with browser_profile() as profile, ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
        browser_log = profile / "chromium.log"
        with browser_log.open("w", encoding="utf-8") as log:
            chrome = subprocess.Popen(
                [chromium, "--headless", "--no-sandbox", "--disable-dev-shm-usage", "--disable-background-networking",
                 "--remote-debugging-port=0", f"--user-data-dir={profile}", "about:blank"],
                stdout=subprocess.DEVNULL, stderr=log, env={**os.environ, "TMPDIR": "/tmp"}, start_new_session=True,
            )
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            port_file = profile / "DevToolsActivePort"
            deadline = time.monotonic() + 15
            while not port_file.is_file() and chrome.poll() is None and time.monotonic() < deadline:
                time.sleep(0.05)
            if not port_file.is_file():
                raise RuntimeError(f"Chromium failed to open DevTools port: {browser_log.read_text()[-2000:]}")
            port = int(port_file.read_text(encoding="ascii").splitlines()[0])
            with urllib.request.urlopen(f"http://127.0.0.1:{port}/json/list", timeout=5) as response:
                targets = json.load(response)
            page_ws = next(target["webSocketDebuggerUrl"] for target in targets if target["type"] == "page")
            with ws_connect(page_ws) as sock:
                cdp_call(sock, 1, "Profiler.enable")
                cdp_call(sock, 2, "Profiler.startPreciseCoverage", {"callCount": True, "detailed": True})
                cdp_call(sock, 3, "Page.enable")
                cdp_call(sock, 4, "Page.navigate", {"url": f"http://127.0.0.1:{server.server_port}/"})
                try:
                    result = results.get(timeout=40)
                except queue.Empty as error:
                    raise RuntimeError(f"Browser fixture did not report completion: {browser_log.read_text()[-2000:]}") from error
                if result != expected:
                    raise RuntimeError(f"Browser smoke failed: {result}")
                coverage = cdp_call(sock, 5, "Profiler.takePreciseCoverage")["result"]
                if module_paths:
                    expression = """Promise.all(Object.entries(%s).map(async ([name, path]) => {
                      const wasm = await (await import(path)).default();
                      const profile = wasm.openfood_wasm_coverage();
                      const address = Number(profile & 0xffffffffn);
                      const length = Number(profile >> 32n);
                      if (!length) throw new Error('Empty module profile: ' + name);
                      const bytes = new Uint8Array(wasm.memory.buffer, address, length);
                      const response = await fetch('/profile/' + name, {method: 'POST', body: bytes});
                      if (!response.ok) throw new Error('Could not store module profile: ' + name);
                    }))""" % json.dumps(module_paths)
                    capture = cdp_call(sock, 6, "Runtime.evaluate", {"expression": expression, "awaitPromise": True})
                    if "exceptionDetails" in capture:
                        raise RuntimeError(f"Wasm profile capture failed: {capture['exceptionDetails']}")
                cdp_call(sock, 7, "Profiler.stopPreciseCoverage")
                return coverage
        finally:
            # Terminate Chromium and its children before removing the shared profile.
            with suppress(ProcessLookupError):
                os.killpg(chrome.pid, signal.SIGTERM)
            with suppress(subprocess.TimeoutExpired):
                chrome.wait(timeout=5)
            with suppress(ProcessLookupError):
                os.killpg(chrome.pid, signal.SIGKILL)
            chrome.wait()
            server.shutdown()


def main() -> int:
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
        inventory = verify_files(consumer / "node_modules", ROOT / "packages/javascript")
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

        traces: dict[str, list[list[tuple[int, int, int]]]] = {}
        for cov_file in node_cov_dir.glob("coverage-*.json"):
            data = json.loads(cov_file.read_text(encoding="utf-8"))
            collect_ranges(data.get("result", []), map_package_js_url, traces)

        collect_ranges(run_browser(consumer, chromium), map_package_js_url, traces)

        tot_cov = 0
        tot_lines = 0
        for rel in sorted(inventory):
            src_path = consumer / "node_modules" / rel
            c, t = required_line_coverage(src_path, traces.get(rel, []))
            tot_cov += c
            tot_lines += t
            pct = (100.0 * c / t) if t else 0.0
            print(f"{rel:32s} {c:4d}/{t:4d} ({pct:6.2f}%)")
        agg = (100.0 * tot_cov / tot_lines) if tot_lines else 0.0
        print(f"{'AGGREGATE':32s} {tot_cov:4d}/{tot_lines:4d} ({agg:6.2f}%) [min {MIN_JS_LINES:.1f}%]")
        if agg < MIN_JS_LINES:
            print(
                f"FAIL: JavaScript production coverage {agg:.2f}% is below required {MIN_JS_LINES:.1f}%.",
                file=sys.stderr,
            )
            return 1
        return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (RuntimeError, ValueError) as error:
        raise SystemExit(str(error)) from error
