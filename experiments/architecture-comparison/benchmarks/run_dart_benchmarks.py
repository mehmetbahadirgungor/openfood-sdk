#!/usr/bin/env python3
"""Complete only the Dart rows after another language benchmark was interrupted."""

import json
import os
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parents[1]
RESULTS = ROOT / "results"
sys.path.insert(0, str(ROOT / "benchmarks"))
import run_benchmarks as bench


def main():
    raw_path = RESULTS / "benchmark-raw.jsonl"
    build_path = RESULTS / "build-raw.jsonl"
    existing_rows = [json.loads(line) for line in raw_path.read_text().splitlines() if line]
    metadata = next(row for row in existing_rows if row["row_type"] == "metadata")
    build_records = [json.loads(line) for line in build_path.read_text().splitlines() if line]

    def save_build(record):
        build_records.append(record)
        build_path.write_text(
            "\n".join(json.dumps(item, separators=(",", ":")) for item in build_records) + "\n"
        )

    server = subprocess.Popen(
        [sys.executable, str(ROOT / "server.py")],
        cwd=REPO,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    try:
        server_line = server.stdout.readline().strip()
        if not server_line.startswith("PORT="):
            raise RuntimeError(f"fixture server did not start: {server_line} {server.stderr.read()}")
        env = os.environ.copy()
        env["BASE_URL"] = f"http://127.0.0.1:{server_line.partition('=')[2]}"
        env["FIXTURES_DIR"] = str(ROOT / "fixtures")
        with tempfile.TemporaryDirectory(prefix="openfood-architecture-dart-bench-") as temp_dir:
            temp = Path(temp_dir)
            project_root = temp / "dart-projects"
            project_root.mkdir()
            app, library, dart_env = bench.create_dart_a_project(
                project_root, temp / "cargo-dart", env, save_build
            )
            worker_plan = [
                (
                    "b",
                    ["dart", str(ROOT / "benchmarks" / "worker_dart_b.dart")],
                    REPO,
                    {},
                ),
                (
                    "a",
                    [
                        "dart",
                        f"--packages={app / '.dart_tool' / 'package_config.json'}",
                        str(app / "lib" / "bench_worker.dart"),
                    ],
                    app,
                    {"OPENFOOD_RUST_LIB": str(library)},
                ),
            ]
            for architecture, command, cwd, extra in worker_plan:
                worker_env = env.copy()
                worker_env.update(extra)
                worker_env["ARCH"] = architecture
                result = bench.run_worker(f"{architecture}-dart", command, cwd, worker_env)
                result["source_commit"] = metadata["commit"]
                result["captured_at_utc"] = datetime.now(timezone.utc).isoformat()
                with raw_path.open("a", encoding="utf-8") as raw:
                    raw.write(json.dumps(result, separators=(",", ":")) + "\n")
                    raw.flush()
                print(
                    f"PASS {architecture}/dart: "
                    f"p95={result['result']['latency_summary_ns']['end_to_end_p95'] / 1e6:.3f}ms, "
                    f"peakRSS={result['peak_rss_bytes_parent'] / (1024 * 1024):.1f}MiB",
                    flush=True,
                )
    finally:
        server.terminate()
        try:
            server.wait(timeout=3)
        except subprocess.TimeoutExpired:
            server.kill()
            server.wait()


if __name__ == "__main__":
    main()
