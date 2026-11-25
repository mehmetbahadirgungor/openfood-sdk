#!/usr/bin/env python3
"""Start the common local fixture server and run ecosystem contract clients."""

import argparse
import os
import subprocess
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parents[1]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("architecture", choices=("a", "b"))
    args = parser.parse_args()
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
            error = server.stderr.read()
            raise RuntimeError(f"fixture server failed to start: {line} {error}")
        env = os.environ.copy()
        env["BASE_URL"] = f"http://127.0.0.1:{line.partition('=')[2]}"
        commands = [
            [sys.executable, str(ROOT / f"architecture-{args.architecture}/python/contract.py")],
            ["node", str(ROOT / f"architecture-{args.architecture}/javascript/contract.mjs")],
            ["dart", str(ROOT / f"architecture-{args.architecture}/dart/contract.dart")],
        ]
        for command in commands:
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
