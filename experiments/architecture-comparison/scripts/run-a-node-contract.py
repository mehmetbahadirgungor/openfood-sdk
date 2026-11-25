#!/usr/bin/env python3
"""Run the Architecture A NAPI-RS contract with the shared HTTP fixture."""

import os
import subprocess
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parents[1]


def main():
    server = subprocess.Popen(
        [sys.executable, str(ROOT / "server.py")],
        cwd=REPO,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    try:
        line = server.stdout.readline().strip()
        if not line.startswith("PORT="):
            raise RuntimeError(f"fixture server failed: {line} {server.stderr.read()}")
        env = os.environ.copy()
        env["BASE_URL"] = f"http://127.0.0.1:{line.partition('=')[2]}"
        if "OPENFOOD_A_NODE_LIB" not in env:
            raise RuntimeError("OPENFOOD_A_NODE_LIB must point to the built NAPI addon")
        command = ["node", str(ROOT / "architecture-a/javascript/contract.mjs")]
        print(f"$ {' '.join(command)}", flush=True)
        subprocess.run(command, cwd=REPO, env=env, check=True)
    finally:
        server.terminate()
        try:
            server.wait(timeout=3)
        except subprocess.TimeoutExpired:
            server.kill()
            server.wait()


if __name__ == "__main__":
    main()
