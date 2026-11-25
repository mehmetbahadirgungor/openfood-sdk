#!/usr/bin/env python3
"""Build both prototypes and retain repeated, local-only benchmark samples."""

import json
import os
import platform
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from datetime import datetime, timezone
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parents[1]
ARCH_A = ROOT / "architecture-a"
ARCH_B = ROOT / "architecture-b"
FIXTURES = ROOT / "fixtures"
RESULTS = ROOT / "results"
FRB_VERSION = "2.13.0"
MATURIN_VERSION = "1.10.2"
PYTHON_BINDING_VERSION = "3.14"


def elapsed_run(label, command, cwd, env=None, *, capture=False):
    started = time.perf_counter_ns()
    print(f"$ {' '.join(map(str, command))}", flush=True)
    completed = subprocess.run(
        command,
        cwd=cwd,
        env=env,
        check=True,
        text=True,
        stdout=subprocess.PIPE if capture else None,
        stderr=subprocess.PIPE if capture else None,
    )
    duration = time.perf_counter_ns() - started
    record = {"label": label, "command": list(map(str, command)), "duration_ns": duration}
    if capture:
        record["stdout"] = completed.stdout
        record["stderr"] = completed.stderr
    print(f"DONE {label}: {duration / 1e9:.3f}s", flush=True)
    return record, completed


def proc_rss(pid):
    try:
        for line in Path(f"/proc/{pid}/status").read_text().splitlines():
            if line.startswith("VmRSS:"):
                return int(line.split()[1]) * 1024
    except (FileNotFoundError, ProcessLookupError):
        return None
    return None


def proc_cpu_ns(pid):
    try:
        stat = Path(f"/proc/{pid}/stat").read_text()
    except (FileNotFoundError, ProcessLookupError):
        return None
    fields = stat[stat.rfind(")") + 2 :].split()
    ticks = int(fields[11]) + int(fields[12])
    return ticks * 10_000_000  # Linux USER_HZ is 100 on the recorded host.


def run_worker(label, command, cwd, env):
    process = subprocess.Popen(
        command,
        cwd=cwd,
        env=env,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        bufsize=1,
    )
    first_line = process.stdout.readline()
    try:
        ready = json.loads(first_line)
    except json.JSONDecodeError as error:
        stdout_tail = process.stdout.read()
        stderr = process.stderr.read()
        process.wait()
        raise RuntimeError(
            f"{label} did not emit its ready record; first={first_line!r}; "
            f"stdout={stdout_tail!r}; stderr={stderr!r}"
        ) from error
    if ready.get("type") != "ready":
        raise RuntimeError(f"{label} returned an unexpected handshake: {ready}")

    idle_rss = proc_rss(process.pid) or ready.get("idle_rss_bytes", 0)
    peak = idle_rss
    peak_lock = threading.Lock()
    finished = threading.Event()

    def poll_memory():
        nonlocal peak
        while not finished.is_set():
            value = proc_rss(process.pid)
            if value is not None:
                with peak_lock:
                    peak = max(peak, value)
            finished.wait(0.005)

    monitor = threading.Thread(target=poll_memory, daemon=True)
    monitor.start()
    cpu_start = proc_cpu_ns(process.pid)
    started = time.perf_counter_ns()
    process.stdin.write("start\n")
    process.stdin.flush()
    process.stdin.close()
    result_line = process.stdout.readline()
    total_wall = time.perf_counter_ns() - started
    cpu_end = proc_cpu_ns(process.pid)
    final_rss = proc_rss(process.pid)
    exit_code = process.wait()
    finished.set()
    monitor.join()
    stderr = process.stderr.read()
    if exit_code != 0:
        raise RuntimeError(f"{label} exited {exit_code}; result={result_line!r}; stderr={stderr}")
    result = json.loads(result_line)
    with peak_lock:
        measured_peak = peak
    return {
        "row_type": "benchmark",
        "label": label,
        "architecture": result["architecture"],
        "language": result["language"],
        "ready": ready,
        "result": result,
        "idle_rss_bytes_parent": idle_rss,
        "peak_rss_bytes_parent": measured_peak,
        "rss_after_bytes_parent": final_rss,
        "parent_cpu_ns": None if cpu_start is None or cpu_end is None else cpu_end - cpu_start,
        "parent_wall_ns": total_wall,
        "stderr": stderr,
    }


def create_dart_a_project(project, target, env, save_build):
    app_name = "openfood_architecture_comparison_a"
    run_env = env.copy()
    run_env["CARGO_TARGET_DIR"] = str(target)
    record, _ = elapsed_run(
        "dart_a_template_create",
        ["flutter_rust_bridge_codegen", "create", app_name, "--platforms", "linux", "--skip-fvm-install"],
        project,
        run_env,
    )
    save_build(record)
    app = project / app_name
    api = app / "rust" / "src" / "api"
    api.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(ARCH_A / "dart" / "api.rs", api / "comparison.rs")
    modules = api / "mod.rs"
    value = modules.read_text()
    if "pub mod comparison;" not in value:
        modules.write_text(value + "\npub mod comparison;\n")
    cargo = app / "rust" / "Cargo.toml"
    manifest = cargo.read_text()
    deps = (
        f'async-trait = "=0.1.89"\n'
        f'openfood-architecture-comparison-core = {{ path = "{ARCH_A / "rust-core"}" }}\n'
        'serde_json = "=1.0.154"\n'
        'tokio = { version = "=1.54.1", features = ["macros", "rt-multi-thread", "sync", "time"] }\n'
    )
    cargo.write_text(manifest.replace("[dependencies]\n", "[dependencies]\n" + deps, 1))
    config = app / "flutter_rust_bridge.yaml"
    config_text = config.read_text()
    if "stop_on_error:" not in config_text:
        config_text += "\nstop_on_error: true\n"
    if "type_64bit_int:" not in config_text:
        config_text += "type_64bit_int: true\n"
    config.write_text(config_text)
    record, _ = elapsed_run("dart_a_codegen", ["flutter_rust_bridge_codegen", "generate"], app, run_env)
    save_build(record)
    record, _ = elapsed_run("dart_a_pub_get", ["dart", "pub", "get", "--offline"], app, run_env)
    save_build(record)
    worker = app / "lib" / "bench_worker.dart"
    shutil.copyfile(ARCH_A / "dart" / "bench_worker.dart", worker)
    record, _ = elapsed_run(
        "dart_a_release_build",
        ["cargo", "build", "--release", "--manifest-path", str(cargo)],
        app,
        run_env,
    )
    save_build(record)
    library = target / "release" / "librust_lib_openfood_architecture_comparison_a.so"
    if not library.exists():
        raise FileNotFoundError(f"missing generated Dart Rust library: {library}")
    return app, library, run_env


def main():
    RESULTS.mkdir(parents=True, exist_ok=True)
    raw_path = RESULTS / "benchmark-raw.jsonl"
    build_path = RESULTS / "build-raw.jsonl"
    raw_path.write_text("")
    build_records = (
        [json.loads(line) for line in build_path.read_text().splitlines() if line]
        if build_path.exists()
        else []
    )

    def save_build(record):
        build_records.append(record)
        build_path.write_text(
            "\n".join(json.dumps(item, separators=(",", ":")) for item in build_records) + "\n"
        )

    meminfo = {}
    for line in Path("/proc/meminfo").read_text().splitlines():
        key, value = line.split(":", 1)
        meminfo[key] = value.strip()
    disk = shutil.disk_usage(REPO)
    system = {
        "captured_at_utc": datetime.now(timezone.utc).isoformat(),
        "commit": subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=REPO, text=True).strip(),
        "platform": platform.platform(),
        "machine": platform.machine(),
        "processor": platform.processor(),
        "python": sys.version,
        "node": subprocess.check_output(["node", "--version"], text=True).strip(),
        "dart": subprocess.check_output(["dart", "--version"], stderr=subprocess.STDOUT, text=True).strip(),
        "flutter_rust_bridge_codegen": subprocess.check_output(
            ["flutter_rust_bridge_codegen", "--version"], stderr=subprocess.STDOUT, text=True
        ).strip(),
        "cpu_model": subprocess.check_output(
            ["bash", "-lc", "lscpu | sed -n 's/^Model name:[[:space:]]*//p' | head -1"], text=True
        ).strip(),
        "meminfo": {
            key: meminfo.get(key)
            for key in ("MemTotal", "MemAvailable", "SwapTotal", "SwapFree")
        },
        "disk_free_bytes": disk.free,
        "loadavg": Path("/proc/loadavg").read_text().strip(),
        "protocol": {
            "warmups": 5,
            "batches": 30,
            "process_ops_per_batch": 50,
            "sequential_ops_per_batch": 20,
            "concurrent_queries_per_batch": [8, 32],
            "providers_per_query": 2,
        },
        "local_only": True,
        "paid_ci_used": False,
    }
    with raw_path.open("a", encoding="utf-8") as raw:
        raw.write(json.dumps({"row_type": "metadata", **system}) + "\n")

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
            base_url = f"http://127.0.0.1:{server_line.partition('=')[2]}"

            with tempfile.TemporaryDirectory(prefix="openfood-architecture-bench-") as temp_dir:
                temp = Path(temp_dir)
                target_root = Path(os.environ.get("ARCH_COMPARISON_TARGET_DIR", temp))
                target_root.mkdir(parents=True, exist_ok=True)
                env = os.environ.copy()
                env["BASE_URL"] = base_url
                env["FIXTURES_DIR"] = str(FIXTURES)

                node_target = target_root / "cargo-node"
                node_crate = ARCH_A / "javascript" / "native"
                record, _ = elapsed_run(
                    "node_a_release_build",
                    ["cargo", "build", "--locked", "--release", "--manifest-path", str(node_crate / "Cargo.toml"), "--target-dir", str(node_target)],
                    REPO,
                    env,
                )
                save_build(record)
                node_addon = node_target / "release" / "libopenfood_comparison_node.so"
                node_file = node_target / "release" / "core.node"
                shutil.copy2(node_addon, node_file)

                python_env_dir = temp / "python-venv"
                elapsed_run("python_benchmark_venv_create", [sys.executable, "-m", "venv", str(python_env_dir)], REPO, env)
                python = python_env_dir / "bin" / "python"
                pip = [str(python), "-m", "pip"]
                record, _ = elapsed_run(
                    "python_benchmark_tools_install",
                    pip + ["install", "--disable-pip-version-check", f"maturin=={MATURIN_VERSION}", "aiohttp==3.14.3", "setuptools==80.9.0"],
                    REPO,
                    env,
                )
                save_build(record)
                py_target = target_root / "cargo-python"
                py_wheels = temp / "python-wheels"
                py_wheels.mkdir()
                py_env = env.copy()
                py_env["CARGO_TARGET_DIR"] = str(py_target)
                a_manifest = ARCH_A / "python" / "native" / "Cargo.toml"
                record, _ = elapsed_run(
                    "python_a_clean_wheel_build",
                    [str(python_env_dir / "bin" / "maturin"), "build", "--release", "--locked", "--manifest-path", str(a_manifest), "--interpreter", str(python), "--out", str(py_wheels)],
                    REPO,
                    py_env,
                )
                save_build(record)
                a_wheel = next(py_wheels.glob("openfood_architecture_comparison_a-*.whl"))
                record, _ = elapsed_run(
                    "python_b_wheel_build",
                    pip + ["wheel", "--no-deps", "--no-build-isolation", "--wheel-dir", str(py_wheels), str(ARCH_B / "python")],
                    REPO,
                    env,
                )
                save_build(record)
                b_wheel = next(py_wheels.glob("openfood_architecture_comparison_b-*.whl"))
                record, _ = elapsed_run(
                    "python_runtime_dependencies_install",
                    pip + ["install", "--disable-pip-version-check", "aiohttp==3.14.3"],
                    REPO,
                    env,
                )
                save_build(record)
                record, _ = elapsed_run(
                    "python_a_wheel_install_for_benchmark",
                    pip + ["install", "--no-index", "--no-deps", str(a_wheel)],
                    REPO,
                    env,
                )
                save_build(record)

                dart_project_root = temp / "dart-projects"
                dart_project_root.mkdir()
                dart_target = target_root / "cargo-dart"
                dart_app, dart_library, dart_env = create_dart_a_project(
                    dart_project_root, dart_target, env, save_build
                )

                common = {
                    "ARCH_A_NODE_ENTRY": str(ARCH_A / "javascript" / "index.mjs"),
                    "ARCH_B_NODE_ENTRY": str(ARCH_B / "javascript" / "sdk.mjs"),
                    "OPENFOOD_A_NODE_LIB": str(node_file),
                }
                worker_plan = [
                    ("python", "b", [str(python), str(ROOT / "benchmarks" / "worker_python.py")], REPO,
                     {"ARCH_B_PYTHON": str(ARCH_B / "python")} ),
                    ("python", "a", [str(python), str(ROOT / "benchmarks" / "worker_python.py")], REPO, {}),
                    ("javascript", "a", ["node", str(ROOT / "benchmarks" / "worker_node.mjs")], REPO, {}),
                    ("javascript", "b", ["node", str(ROOT / "benchmarks" / "worker_node.mjs")], REPO, {}),
                    ("dart", "b", ["dart", str(ROOT / "benchmarks" / "worker_dart_b.dart")], REPO, {}),
                    ("dart", "a", ["dart", f"--packages={dart_app / '.dart_tool' / 'package_config.json'}", str(dart_app / "lib" / "bench_worker.dart")], dart_app, {"OPENFOOD_RUST_LIB": str(dart_library)}),
                ]
                for language, architecture, command, cwd, extra in worker_plan:
                    worker_env = env.copy()
                    worker_env.update(common)
                    worker_env.update(extra)
                    worker_env["ARCH"] = architecture
                    if language == "python" and architecture == "b":
                        worker_env["PYTHONPATH"] = str(ARCH_B / "python")
                    elif language == "python":
                        worker_env.pop("PYTHONPATH", None)
                    if language == "javascript" and architecture == "a":
                        worker_env["OPENFOOD_A_NODE_LIB"] = str(node_file)
                    result = run_worker(f"{architecture}-{language}", command, cwd, worker_env)
                    result["row_type"] = "benchmark"
                    result["source_commit"] = system["commit"]
                    result["captured_at_utc"] = datetime.now(timezone.utc).isoformat()
                    raw.write(json.dumps(result, separators=(",", ":")) + "\n")
                    raw.flush()
                    print(
                        f"PASS {architecture}/{language}: "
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

    build_path.write_text("\n".join(json.dumps(record, separators=(",", ":")) for record in build_records) + "\n")
    print(f"Raw measurements: {raw_path}", flush=True)
    print(f"Build timings: {build_path}", flush=True)


if __name__ == "__main__":
    main()
