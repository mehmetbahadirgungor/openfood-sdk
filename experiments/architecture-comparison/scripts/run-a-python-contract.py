#!/usr/bin/env python3
"""Build/install the PyO3 wheel in a clean venv and run its local contracts."""

import os
import subprocess
import sys
import tempfile
import venv
import shutil
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parents[1]
PYTHON_PROJECT = ROOT / "architecture-a/python"


def run(command, cwd, env=None):
    print(f"$ {' '.join(map(str, command))}", flush=True)
    subprocess.run(command, cwd=cwd, env=env, check=True)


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
        with tempfile.TemporaryDirectory(prefix="openfood-architecture-a-python-") as temporary:
            temporary = Path(temporary)
            environment = temporary / "venv"
            wheels = temporary / "wheels"
            wheels.mkdir()
            venv.EnvBuilder(with_pip=True).create(environment)
            python = environment / "bin/python"
            pip = environment / "bin/pip"
            run([str(pip), "install", "--disable-pip-version-check", "maturin==1.10.2"], REPO)
            maturin = environment / "bin/maturin"
            run([
                str(maturin), "build", "--release", "--locked",
                "--manifest-path", str(PYTHON_PROJECT / "native/Cargo.toml"),
                "--interpreter", str(python), "--out", str(wheels),
            ], PYTHON_PROJECT, env)
            run([
                str(pip), "install", "--no-index", "--find-links", str(wheels),
                "openfood-architecture-comparison-a",
            ], REPO, env)
            consumer = temporary / "consumer"
            consumer.mkdir()
            shutil.copy2(PYTHON_PROJECT / "contract.py", consumer / "contract.py")
            shutil.copytree(ROOT / "fixtures", temporary / "fixtures")
            env["FIXTURES_DIR"] = str(temporary / "fixtures")
            run([str(python), str(consumer / "contract.py")], temporary, env)
    finally:
        server.terminate()
        try:
            server.wait(timeout=3)
        except subprocess.TimeoutExpired:
            server.kill()
            server.wait()


if __name__ == "__main__":
    main()
