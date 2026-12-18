#!/usr/bin/env python3
"""Verify live public HTTPS staging Origin A (PASS) and Origin B (FAIL) in genuine macOS Safari."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import socket
import subprocess
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.request import ProxyHandler, Request, build_opener

LOCAL_HTTP = build_opener(ProxyHandler({}))


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def wd(base: str, path: str, method: str = "GET", body: dict | None = None, timeout: float = 45.0):
    data = None if body is None else json.dumps(body).encode("utf-8")
    req = Request(
        base + path,
        data=data,
        method=method,
        headers={"Content-Type": "application/json"},
    )
    try:
        with LOCAL_HTTP.open(req, timeout=timeout) as resp:
            return json.load(resp)["value"]
    except HTTPError as exc:
        detail = exc.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"WebDriver {method} {path} -> HTTP {exc.code}: {detail}") from exc


def wait_driver(base: str, timeout: float = 20.0) -> None:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            status = wd(base, "/status", timeout=3.0)
            if isinstance(status, dict) and status.get("ready", True):
                return
        except (URLError, OSError, RuntimeError):
            time.sleep(0.2)
    raise RuntimeError("safaridriver did not become ready in time")


def run_origin(base: str, session_id: str, url: str, expect_pass: bool) -> dict[str, object]:
    wd(base, f"/session/{session_id}/url", method="POST", body={"url": url}, timeout=45.0)

    def js(script: str):
        return wd(
            base,
            f"/session/{session_id}/execute/sync",
            method="POST",
            body={"script": script, "args": []},
            timeout=30.0,
        )

    for _ in range(60):
        ready = js("return document.readyState === 'complete' && Boolean(document.getElementById('run'));")
        if ready:
            break
        time.sleep(0.25)

    js(
        """
        window.__cspViolations = [];
        document.addEventListener('securitypolicyviolation', (e) => {
            window.__cspViolations.push(e.violatedDirective + ':' + e.blockedURI);
        });
        return true;
        """
    )

    for _ in range(40):
        clicked = js(
            """
            const btn = document.getElementById('run');
            if (!btn) return false;
            if (!btn.disabled) btn.click();
            return btn.disabled === true;
            """
        )
        if clicked:
            break
        time.sleep(0.25)

    state = None
    deadline = time.monotonic() + 75.0
    while time.monotonic() < deadline:
        state = js(
            """
            return {
                origin: window.location.origin,
                crossOriginIsolated: window.crossOriginIsolated,
                js: document.getElementById('js')?.textContent || '',
                dart: document.getElementById('dart')?.textContent || '',
                cspViolations: window.__cspViolations || [],
            };
            """
        )
        if state["js"] != "JavaScript checks pending" and state["dart"] != "Dart checks pending":
            break
        time.sleep(0.3)

    assert state is not None
    assert state["crossOriginIsolated"] is True, f"Safari crossOriginIsolated false: {state}"
    assert state["cspViolations"] == [], f"Safari CSP violations: {state['cspViolations']}"
    if expect_pass:
        assert state["js"] == "PASS JavaScript staging lookup and search", f"Safari Origin A JS failed: {state}"
        assert state["dart"] == "PASS Dart staging lookup and search", f"Safari Origin A Dart failed: {state}"
    else:
        assert str(state["js"]).startswith("FAIL "), f"Safari Origin B JS unexpectedly passed: {state}"
        assert str(state["dart"]).startswith("FAIL "), f"Safari Origin B Dart unexpectedly passed: {state}"
    return state


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--origin-a", required=True)
    parser.add_argument("--origin-b", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--driver", default="/usr/bin/safaridriver")
    args = parser.parse_args()

    for url in (args.origin_a, args.origin_b):
        if not url.startswith("https://"):
            raise SystemExit(f"Expected https:// staging URL, got: {url!r}")

    port = free_port()
    base = f"http://127.0.0.1:{port}"
    proc = subprocess.Popen(
        [args.driver, "-p", str(port)],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
    )
    session_id = None
    try:
        wait_driver(base)
        session = wd(
            base,
            "/session",
            method="POST",
            body={"capabilities": {"alwaysMatch": {"browserName": "safari"}}},
            timeout=60.0,
        )
        session_id = session["sessionId"]
        caps = session.get("capabilities", {})
        safari_version = f"{caps.get('browserName', 'Safari')} {caps.get('browserVersion', 'unknown')}"

        res_a = run_origin(base, session_id, args.origin_a, expect_pass=True)
        res_b = run_origin(base, session_id, args.origin_b, expect_pass=False)

        report = {
            "browser": safari_version,
            "platform": caps.get("platformName", "macOS"),
            "origin_a": res_a,
            "origin_b": res_b,
        }
        out = Path(args.output)
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        print(json.dumps(report, indent=2))
        print("PASS macOS Safari live public HTTPS staging verification")
        return 0
    finally:
        if session_id:
            try:
                wd(base, f"/session/{session_id}", method="DELETE", timeout=10.0)
            except Exception:
                pass
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()


if __name__ == "__main__":
    raise SystemExit(main())
