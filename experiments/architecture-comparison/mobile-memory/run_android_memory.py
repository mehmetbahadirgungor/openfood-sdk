#!/usr/bin/env python3
"""Build and alternate release Flutter memory probes on one Android emulator."""

import argparse
import hashlib
import json
import os
import platform
import shutil
import socket
import statistics
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path


MOBILE = Path(__file__).resolve().parent
COMPARISON = MOBILE.parent
REPO = COMPARISON.parents[1]
APPS = MOBILE / "build" / "apps"
PACKAGE = "com.example.openfood_mem"
ACTIVITY = PACKAGE + "/.MainActivity"
CONTROL_PORT = 47861
VARIANTS = ("baseline", "a", "b")
ORDERS = (
    ("baseline", "a", "b"),
    ("a", "b", "baseline"),
    ("b", "baseline", "a"),
)
MEMORY_FIELDS = (
    "pss_kb",
    "rss_kb",
    "private_dirty_kb",
    "private_clean_kb",
    "private_kb",
    "swap_pss_kb",
    "heap_size_kb",
    "heap_alloc_kb",
    "heap_free_kb",
    "native_pss_kb",
    "native_rss_kb",
    "native_private_dirty_kb",
    "native_private_clean_kb",
    "native_swap_pss_kb",
    "native_heap_size_kb",
    "native_heap_alloc_kb",
    "native_heap_free_kb",
    "threads",
)


def run(command, *, cwd=None, check=True, timeout=120):
    completed = subprocess.run(
        command,
        cwd=cwd,
        check=False,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        timeout=timeout,
    )
    if check and completed.returncode:
        raise RuntimeError(
            f"command failed ({completed.returncode}): {' '.join(map(str, command))}\n"
            f"{completed.stdout[-5000:]}"
        )
    return completed


def adb_path():
    configured = os.environ.get("ANDROID_ADB")
    if configured:
        return configured
    sdk_adb = Path.home() / "Android" / "Sdk" / "platform-tools" / "adb"
    return str(sdk_adb) if sdk_adb.exists() else (shutil.which("adb") or "adb")


def parse_meminfo(text):
    total = None
    native = None
    for line in text.splitlines():
        values = line.split()
        if values and values[0] == "TOTAL" and len(values) >= 9 and values[1].replace(",", "").isdigit():
            total = [int(value.replace(",", "")) for value in values[1:9]]
        if len(values) >= 10 and values[:2] == ["Native", "Heap"]:
            if values[2].replace(",", "").isdigit():
                native = [int(value.replace(",", "")) for value in values[2:10]]
    if total is None or native is None:
        raise ValueError("Could not parse TOTAL and Native Heap rows from dumpsys meminfo")
    names = (
        "pss_kb",
        "private_dirty_kb",
        "private_clean_kb",
        "swap_pss_kb",
        "rss_kb",
        "heap_size_kb",
        "heap_alloc_kb",
        "heap_free_kb",
    )
    result = {name: value for name, value in zip(names, total)}
    result["private_kb"] = result["private_dirty_kb"] + result["private_clean_kb"]
    result.update(
        {
            "native_pss_kb": native[0],
            "native_private_dirty_kb": native[1],
            "native_private_clean_kb": native[2],
            "native_swap_pss_kb": native[3],
            "native_rss_kb": native[4],
            "native_heap_size_kb": native[5],
            "native_heap_alloc_kb": native[6],
            "native_heap_free_kb": native[7],
        }
    )
    return result


def median(values):
    filtered = [float(value) for value in values if value is not None]
    return statistics.median(filtered) if filtered else None


def serialize_json(value):
    return json.dumps(value, separators=(",", ":"), sort_keys=True)


class AndroidMemoryRun:
    def __init__(self, args):
        self.args = args
        self.adb = adb_path()
        self.serial = args.device
        self.started = time.monotonic()
        self.elapsed_offset_s = 0.0
        self.server = None
        self.server_port = None
        self.forward_created = False
        self.reverse_created = False
        self.output = None
        self.rows = []
        self.device_metadata = {}

    def device(self, *args, check=True, timeout=60):
        return run(
            [self.adb, "-s", self.serial, *map(str, args)],
            check=check,
            timeout=timeout,
        )

    def property(self, name):
        return self.device("shell", "getprop", name).stdout.strip()

    def start_fixture_server(self):
        self.server = subprocess.Popen(
            [sys.executable, str(COMPARISON / "server.py"), "--port", "0"],
            cwd=REPO,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        line = self.server.stdout.readline().strip()
        if not line.startswith("PORT="):
            error = self.server.stderr.read()
            raise RuntimeError(f"fixture server did not report its port: {line} {error}")
        self.server_port = int(line.partition("=")[2])

    def configure_adb_forwarding(self):
        forward_map = run([self.adb, "forward", "--list"], check=True).stdout.splitlines()
        desired = f"{self.serial} tcp:{CONTROL_PORT} tcp:{CONTROL_PORT}"
        if desired not in forward_map:
            run(
                [
                    self.adb,
                    "-s",
                    self.serial,
                    "forward",
                    "--no-rebind",
                    f"tcp:{CONTROL_PORT}",
                    f"tcp:{CONTROL_PORT}",
                ]
            )
            self.forward_created = True

        reverse_map = run([self.adb, "reverse", "--list"], check=True).stdout.splitlines()
        reverse_desired = f"{self.serial} tcp:{self.server_port} tcp:{self.server_port}"
        if reverse_desired not in reverse_map:
            run(
                [
                    self.adb,
                    "-s",
                    self.serial,
                    "reverse",
                    "--no-rebind",
                    f"tcp:{self.server_port}",
                    f"tcp:{self.server_port}",
                ]
            )
            self.reverse_created = True

    def inspect_device(self):
        state = run([self.adb, "devices"], check=True).stdout
        if not any(line.startswith(self.serial + "\tdevice") for line in state.splitlines()):
            raise RuntimeError(f"Android device {self.serial} is not connected")
        guest_meminfo = self.device("shell", "cat", "/proc/meminfo").stdout
        mem_total = next(
            (
                int(line.split()[1])
                for line in guest_meminfo.splitlines()
                if line.startswith("MemTotal:")
            ),
            None,
        )
        cpu_online = self.device(
            "shell", "cat", "/sys/devices/system/cpu/online"
        ).stdout.strip()
        self.device_metadata = {
            "serial": self.serial,
            "model": self.property("ro.product.model"),
            "manufacturer": self.property("ro.product.manufacturer"),
            "api_level": self.property("ro.build.version.sdk"),
            "release": self.property("ro.build.version.release"),
            "abi": self.property("ro.product.cpu.abi"),
            "fingerprint": self.property("ro.build.fingerprint"),
            "is_emulator": self.property("ro.boot.qemu") == "1",
            "emulator_ram_property": self.property("qemu.hw.ramSize"),
            "guest_mem_total_kb": mem_total,
            "online_cpus": cpu_online,
        }
        if not self.device_metadata["is_emulator"]:
            raise RuntimeError(
                "This focused comparison requires an emulator; refusing a physical-device run."
            )
        if self.device_metadata["abi"] != "x86_64":
            raise RuntimeError(
                "This experiment's release APKs target android-x64; current emulator ABI is "
                + self.device_metadata["abi"]
            )

    def build_apps(self):
        if not self.args.skip_prepare:
            run([sys.executable, str(MOBILE / "create_apps.py")], cwd=REPO, timeout=1800)
        if self.args.skip_build:
            return
        sdk_root = Path(
            os.environ.get("ANDROID_SDK_ROOT")
            or os.environ.get("ANDROID_HOME")
            or (Path.home() / "Android" / "Sdk")
        ).expanduser()
        env_path = (
            f"{sdk_root / 'platform-tools'}:"
            f"{sdk_root / 'emulator'}:"
            + os.environ.get("PATH", "")
        )
        env = os.environ.copy()
        env.update(
            {
                "ANDROID_HOME": str(sdk_root),
                "ANDROID_SDK_ROOT": str(sdk_root),
                "CARGO_BUILD_JOBS": "2",
                "PATH": env_path,
            }
        )
        for variant in VARIANTS:
            project = APPS / variant
            command = [
                "flutter",
                "build",
                "apk",
                "--release",
                "--no-pub",
                "--target-platform=android-x64",
            ]
            print("$ " + " ".join(command) + f" ({variant})", flush=True)
            completed = subprocess.run(
                command,
                cwd=project,
                env=env,
                check=False,
                text=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                timeout=1800,
            )
            if completed.returncode:
                raise RuntimeError(
                    f"{variant} release build failed ({completed.returncode})\n"
                    f"{completed.stdout[-8000:]}"
                )
            apk = self.apk_path(variant)
            print(
                f"BUILT {variant}: {apk.stat().st_size} bytes; "
                f"{completed.stdout[-400:].strip()}",
                flush=True,
            )

    def apk_path(self, variant):
        return APPS / variant / "build" / "app" / "outputs" / "flutter-apk" / "app-release.apk"

    def app_control(self, request, timeout=15):
        payload = (serialize_json(request) + "\n").encode()
        with socket.create_connection(("127.0.0.1", CONTROL_PORT), timeout=timeout) as client:
            client.sendall(payload)
            response = client.makefile("rb").readline()
        if not response:
            raise RuntimeError(f"Flutter app returned no response to {request}")
        result = json.loads(response)
        if not result.get("ok"):
            raise RuntimeError(f"Flutter app rejected {request}: {result}")
        return result

    def wait_for_app(self):
        deadline = time.monotonic() + 90
        last_error = None
        while time.monotonic() < deadline:
            try:
                status = self.app_control({"action": "status"}, timeout=3)
                if status.get("threads"):
                    return status
            except (OSError, RuntimeError, json.JSONDecodeError) as error:
                last_error = error
            time.sleep(1)
        raise RuntimeError(f"Flutter control server did not become ready: {last_error}")

    def install_and_launch(self, variant):
        self.device("shell", "am", "force-stop", PACKAGE, check=False)
        self.device("uninstall", PACKAGE, check=False)
        self.device("install", "-r", self.apk_path(variant), timeout=180)
        run_as = self.device("shell", "run-as", PACKAGE, "id", check=False)
        if run_as.returncode == 0:
            raise RuntimeError(f"{variant} APK is debuggable; expected a release APK")
        self.device("shell", "am", "start", "-W", "-n", ACTIVITY, timeout=90)
        self.wait_for_app()
        pid = self.device("shell", "pidof", "-s", PACKAGE).stdout.strip()
        if not pid:
            raise RuntimeError(f"Could not find process for {PACKAGE}")
        return int(pid)

    def capture(
        self, variant, run_id, round_index, order_index, phase, pid, *, extra=None
    ):
        status = self.app_control({"action": "snapshot"})
        meminfo = self.device("shell", "dumpsys", "meminfo", pid, timeout=30).stdout
        memory = parse_meminfo(meminfo)
        memory["threads"] = status.get("threads")
        timestamp = datetime.now(timezone.utc).isoformat()
        row = {
            "row_type": "sample",
            "timestamp_utc": timestamp,
            "elapsed_since_start_s": round(
                self.elapsed_offset_s + time.monotonic() - self.started, 3
            ),
            "run_id": run_id,
            "round": round_index,
            "order_index": order_index,
            "variant": variant,
            "phase": phase,
            "status": status,
            "memory": memory,
        }
        if extra:
            row.update(extra)
        self.rows.append(row)
        self.output.write(serialize_json(row) + "\n")
        self.output.flush()
        return row

    def sample_window(
        self, variant, run_id, round_index, order_index, phase, pid, duration_s
    ):
        deadline = time.monotonic() + duration_s
        samples = []
        while True:
            started = time.monotonic()
            samples.append(
                self.capture(variant, run_id, round_index, order_index, phase, pid)
            )
            if time.monotonic() >= deadline:
                break
            time.sleep(max(0.0, min(self.args.sample_interval, deadline - time.monotonic())))
        return samples

    def measure_workload(
        self,
        variant,
        run_id,
        round_index,
        order_index,
        phase,
        pid,
        *,
        mode,
        duration_s,
        concurrency,
    ):
        self.app_control(
            {
                "action": "startWorkload",
                "mode": mode,
                "durationMs": int(duration_s * 1000),
                "concurrency": concurrency,
            }
        )
        samples = []
        while True:
            row = self.capture(variant, run_id, round_index, order_index, phase, pid)
            samples.append(row)
            status = row["status"]
            if not status.get("running"):
                if status.get("errors", 0):
                    raise RuntimeError(
                        f"{variant} {mode} workload had {status['errors']} SDK errors"
                    )
                if variant != "baseline" and status.get("completedOperations", 0) == 0:
                    raise RuntimeError(f"{variant} {mode} workload completed no searches")
                break
            time.sleep(self.args.sample_interval)
        return samples

    def run_app(self, variant, round_index, order_index):
        run_id = f"r{round_index}_{variant}"
        pid = self.install_and_launch(variant)
        print(f"RUN {run_id}: process={pid}, emulator order position={order_index}", flush=True)

        before = self.sample_window(
            variant,
            run_id,
            round_index,
            order_index,
            "before_sdk_initialization",
            pid,
            self.args.before_seconds,
        )
        init_started = time.monotonic()
        init = self.app_control(
            {
                "action": "initialize",
                "baseUrl": f"http://127.0.0.1:{self.server_port}",
            }
        )
        init_elapsed_ms = (time.monotonic() - init_started) * 1000
        self.capture(
            variant,
            run_id,
            round_index,
            order_index,
            "immediately_after_initialization",
            pid,
            extra={
                "initialization_wall_ms": round(init_elapsed_ms, 3),
                "sdk_available": init["available"],
            },
        )

        self.sample_window(
            variant,
            run_id,
            round_index,
            order_index,
            "idle_after_initialization",
            pid,
            self.args.idle_seconds,
        )
        self.measure_workload(
            variant,
            run_id,
            round_index,
            order_index,
            "realistic_sequential_search",
            pid,
            mode="sequential",
            duration_s=self.args.sequential_seconds,
            concurrency=1,
        )
        self.measure_workload(
            variant,
            run_id,
            round_index,
            order_index,
            "peak_concurrent_search",
            pid,
            mode="concurrent",
            duration_s=self.args.concurrent_seconds,
            concurrency=8,
        )
        self.sample_window(
            variant,
            run_id,
            round_index,
            order_index,
            "after_searches",
            pid,
            self.args.after_search_seconds,
        )
        self.measure_workload(
            variant,
            run_id,
            round_index,
            order_index,
            "prolonged_repeated_usage",
            pid,
            mode="sustained",
            duration_s=self.args.prolonged_seconds,
            concurrency=4,
        )
        self.sample_window(
            variant,
            run_id,
            round_index,
            order_index,
            "after_prolonged_usage",
            pid,
            self.args.after_prolonged_seconds,
        )
        self.app_control({"action": "dispose"})
        self.capture(
            variant,
            run_id,
            round_index,
            order_index,
            "immediately_after_disposal",
            pid,
        )
        self.sample_window(
            variant,
            run_id,
            round_index,
            order_index,
            "idle_after_disposal",
            pid,
            self.args.after_dispose_seconds,
        )
        self.device("shell", "am", "force-stop", PACKAGE, check=False)
        self.device("uninstall", PACKAGE, check=False)
        print(f"DONE {run_id}", flush=True)

    def metadata(self):
        release_apks = {}
        for variant in VARIANTS:
            apk = self.apk_path(variant)
            release_apks[variant] = {
                "path": str(apk.relative_to(REPO)),
                "size_bytes": apk.stat().st_size,
                "sha256": hashlib.sha256(apk.read_bytes()).hexdigest(),
            }
        return {
            "row_type": "metadata",
            "captured_at_utc": datetime.now(timezone.utc).isoformat(),
            "host": {
                "platform": platform.platform(),
                "machine": platform.machine(),
                "processor": platform.processor(),
                "python": platform.python_version(),
                "flutter": run(["flutter", "--version"], check=True, timeout=30).stdout.splitlines()[:3],
                "adb": run([self.adb, "version"], check=True).stdout.splitlines()[:2],
            },
            "git_revision": run(
                ["git", "rev-parse", "HEAD"], cwd=REPO, check=True
            ).stdout.strip(),
            "release_apks": release_apks,
            "device": self.device_metadata,
            "emulator_only": True,
            "physical_device_measured": False,
            "paid_ci_used": False,
            "fixtures": "experiments/architecture-comparison/fixtures; local HTTP; adb reverse",
            "sample_interval_s": self.args.sample_interval,
            "repeats": self.args.repeats,
            "order_by_round": [list(order) for order in ORDERS[: self.args.repeats]],
            "durations_s": {
                "before_sdk_initialization": self.args.before_seconds,
                "idle_after_initialization": self.args.idle_seconds,
                "realistic_sequential_search": self.args.sequential_seconds,
                "peak_concurrent_search": self.args.concurrent_seconds,
                "after_searches": self.args.after_search_seconds,
                "prolonged_repeated_usage": self.args.prolonged_seconds,
                "after_prolonged_usage": self.args.after_prolonged_seconds,
                "idle_after_disposal": self.args.after_dispose_seconds,
            },
            "sampling": "adb dumpsys meminfo process TOTAL/Native Heap rows; app /proc/self/status thread count",
            "memory_units": "KiB for dumpsys values; threads are counts",
            "elapsed_clock": "active runner time; resume downtime is excluded; UTC timestamps are authoritative",
        }

    def summarize(self):
        records_by_run = {}
        for row in self.rows:
            key = row["run_id"]
            records_by_run.setdefault(key, []).append(row)

        run_summary = {}
        for run_id, rows in records_by_run.items():
            variant = rows[0]["variant"]
            round_index = rows[0]["round"]
            phases = {}
            by_phase = {}
            for row in rows:
                by_phase.setdefault(row["phase"], []).append(row)
            for phase, phase_rows in by_phase.items():
                memory = {}
                for field in MEMORY_FIELDS:
                    values = [row["memory"].get(field) for row in phase_rows]
                    memory[field] = {
                        "median": median(values),
                        "peak": max((value for value in values if value is not None), default=None),
                    }
                phases[phase] = memory
            init_row = next(
                (
                    row
                    for row in by_phase.get("immediately_after_initialization", [])
                    if "initialization_wall_ms" in row
                ),
                None,
            )
            workloads = {}
            for phase in (
                "realistic_sequential_search",
                "peak_concurrent_search",
                "prolonged_repeated_usage",
            ):
                phase_rows = by_phase.get(phase, [])
                if phase_rows:
                    workloads[phase] = {
                        "completed_operations": phase_rows[-1]["status"].get(
                            "completedOperations", 0
                        ),
                        "errors": max(
                            row["status"].get("errors", 0) for row in phase_rows
                        ),
                    }
            sustained = by_phase.get("prolonged_repeated_usage", [])
            if sustained:
                ordered = sorted(sustained, key=lambda row: row["elapsed_since_start_s"])
                first_edge = ordered[: min(15, len(ordered))]
                last_edge = ordered[-min(15, len(ordered)) :]
                growth = {}
                elapsed_min = max(
                    0.001,
                    (ordered[-1]["elapsed_since_start_s"] - ordered[0]["elapsed_since_start_s"])
                    / 60.0,
                )
                for field in MEMORY_FIELDS:
                    start_value = median(
                        [row["memory"].get(field) for row in first_edge]
                    )
                    end_value = median([row["memory"].get(field) for row in last_edge])
                    growth[field] = {
                        "start_median": start_value,
                        "end_median": end_value,
                        "change": None
                        if start_value is None or end_value is None
                        else end_value - start_value,
                        "change_per_minute": None
                        if start_value is None or end_value is None
                        else (end_value - start_value) / elapsed_min,
                    }
                phases["prolonged_growth"] = growth
            run_summary[run_id] = {
                "variant": variant,
                "round": round_index,
                "sample_count": len(rows),
                "initialization_wall_ms": (
                    init_row.get("initialization_wall_ms") if init_row else None
                ),
                "workloads": workloads,
                "phases": phases,
            }

        aggregate = {}
        for variant in VARIANTS:
            variant_runs = [
                item for item in run_summary.values() if item["variant"] == variant
            ]
            phase_names = sorted(
                {
                    phase
                    for item in variant_runs
                    for phase in item["phases"]
                }
            )
            phases = {}
            for phase in phase_names:
                fields = {}
                for field in MEMORY_FIELDS:
                    medians = [
                        item["phases"][phase][field]["median"]
                        for item in variant_runs
                        if phase in item["phases"]
                        and field in item["phases"][phase]
                        and item["phases"][phase][field].get("median") is not None
                    ]
                    peaks = [
                        item["phases"][phase][field]["peak"]
                        for item in variant_runs
                        if phase in item["phases"]
                        and field in item["phases"][phase]
                        and item["phases"][phase][field].get("peak") is not None
                    ]
                    if medians or peaks:
                        fields[field] = {
                            "median_of_run_medians": median(medians),
                            "run_median_min": min(medians) if medians else None,
                            "run_median_max": max(medians) if medians else None,
                            "median_of_run_peaks": median(peaks) if peaks else None,
                            "run_peak_min": min(peaks) if peaks else None,
                            "run_peak_max": max(peaks) if peaks else None,
                        }
                if phase == "prolonged_growth":
                    for field in MEMORY_FIELDS:
                        changes = [
                            item["phases"][phase][field]["change"]
                            for item in variant_runs
                            if phase in item["phases"]
                            and item["phases"][phase][field]["change"] is not None
                        ]
                        if changes:
                            fields[field] = {
                                "median_change": median(changes),
                                "run_change_min": min(changes),
                                "run_change_max": max(changes),
                                "median_change_per_minute": median(
                                    [
                                        item["phases"][phase][field]["change_per_minute"]
                                        for item in variant_runs
                                        if phase in item["phases"]
                                    ]
                                ),
                            }
                phases[phase] = fields
            init_times = [
                item["initialization_wall_ms"]
                for item in variant_runs
                if item.get("initialization_wall_ms") is not None
            ]
            workload_phases = sorted(
                {
                    phase
                    for item in variant_runs
                    for phase in item.get("workloads", {})
                }
            )
            workloads = {}
            for phase in workload_phases:
                counts = [
                    item["workloads"][phase]["completed_operations"]
                    for item in variant_runs
                    if phase in item.get("workloads", {})
                ]
                error_counts = [
                    item["workloads"][phase]["errors"]
                    for item in variant_runs
                    if phase in item.get("workloads", {})
                ]
                workloads[phase] = {
                    "median_completed_operations": median(counts),
                    "run_min_completed_operations": min(counts),
                    "run_max_completed_operations": max(counts),
                    "max_errors": max(error_counts),
                }
            aggregate[variant] = {
                "run_count": len(variant_runs),
                "initialization_wall_ms": {
                    "median": median(init_times),
                    "run_min": min(init_times) if init_times else None,
                    "run_max": max(init_times) if init_times else None,
                },
                "workloads": workloads,
                "phases": phases,
            }

        deltas = {}
        phases_to_compare = (
            "before_sdk_initialization",
            "immediately_after_initialization",
            "idle_after_initialization",
            "realistic_sequential_search",
            "peak_concurrent_search",
            "after_searches",
            "prolonged_repeated_usage",
            "after_prolonged_usage",
            "immediately_after_disposal",
            "idle_after_disposal",
            "prolonged_growth",
        )
        for variant in ("a", "b"):
            variant_deltas = {}
            for phase in phases_to_compare:
                phase_metrics = {}
                for field in MEMORY_FIELDS:
                    differences = []
                    peak_differences = []
                    for round_index in range(1, self.args.repeats + 1):
                        variant_run = run_summary.get(f"r{round_index}_{variant}")
                        baseline_run = run_summary.get(f"r{round_index}_baseline")
                        if not variant_run or not baseline_run:
                            continue
                        if phase == "prolonged_growth":
                            variant_value = (
                                variant_run["phases"]
                                .get(phase, {})
                                .get(field, {})
                                .get("change")
                            )
                            baseline_value = (
                                baseline_run["phases"]
                                .get(phase, {})
                                .get(field, {})
                                .get("change")
                            )
                        else:
                            variant_value = (
                                variant_run["phases"]
                                .get(phase, {})
                                .get(field, {})
                                .get("median")
                            )
                            baseline_value = (
                                baseline_run["phases"]
                                .get(phase, {})
                                .get(field, {})
                                .get("median")
                            )
                        if variant_value is not None and baseline_value is not None:
                            differences.append(variant_value - baseline_value)
                        if phase != "prolonged_growth":
                            variant_peak = (
                                variant_run["phases"]
                                .get(phase, {})
                                .get(field, {})
                                .get("peak")
                            )
                            baseline_peak = (
                                baseline_run["phases"]
                                .get(phase, {})
                                .get(field, {})
                                .get("peak")
                            )
                            if variant_peak is not None and baseline_peak is not None:
                                peak_differences.append(variant_peak - baseline_peak)
                    if differences:
                        phase_metrics[field] = {
                            "median_delta_vs_baseline": median(differences),
                            "round_delta_min": min(differences),
                            "round_delta_max": max(differences),
                        }
                        if peak_differences:
                            phase_metrics[field].update(
                                {
                                    "median_peak_delta_vs_baseline": median(
                                        peak_differences
                                    ),
                                    "round_peak_delta_min": min(peak_differences),
                                    "round_peak_delta_max": max(peak_differences),
                                }
                            )
                if phase_metrics:
                    variant_deltas[phase] = phase_metrics
            deltas[variant] = variant_deltas

        return {
            "metadata": {
                "generated_at_utc": datetime.now(timezone.utc).isoformat(),
                "method": "median within each fresh process, then median/range across three Latin-square rounds",
                "baseline_deltas": "paired by round; baseline app follows the same phase timings but performs no SDK calls",
                "prolonged_growth": "median of first and last 15 one-second samples in each sustained phase",
                "units": "KiB except initialization duration in raw immediate sample; threads are counts",
            },
            "variants": aggregate,
            "incremental_memory_vs_baseline": deltas,
            "runs": run_summary,
        }

    def load_for_resume(self, output_path):
        lines = output_path.read_text().splitlines()
        records = []
        for index, line in enumerate(lines):
            try:
                records.append(json.loads(line))
            except json.JSONDecodeError:
                if index != len(lines) - 1:
                    raise RuntimeError(
                        f"Malformed JSONL record at line {index + 1}; refusing resume"
                    )
                print("RESUME: discarding an incomplete final JSONL line", flush=True)

        if not records or records[0].get("row_type") != "metadata":
            raise RuntimeError("Cannot resume: raw log has no metadata record")
        saved_metadata = records[0]
        if saved_metadata.get("repeats") != self.args.repeats:
            raise RuntimeError("Cannot resume: repeat count differs from the raw log")
        for key, value in self.device_metadata.items():
            if saved_metadata.get("device", {}).get(key) != value:
                raise RuntimeError(
                    f"Cannot resume: emulator metadata changed for {key}"
                )
        for variant in VARIANTS:
            apk = self.apk_path(variant)
            digest = hashlib.sha256(apk.read_bytes()).hexdigest()
            expected = (
                saved_metadata.get("release_apks", {}).get(variant, {}).get("sha256")
            )
            if digest != expected:
                raise RuntimeError(
                    f"Cannot resume: {variant} release APK differs from the raw log"
                )

        samples = [record for record in records[1:] if record.get("row_type") == "sample"]
        by_run = {}
        for row in samples:
            by_run.setdefault(row["run_id"], []).append(row)
        completed_runs = {
            run_id
            for run_id, run_rows in by_run.items()
            if run_rows[-1]["phase"] == "idle_after_disposal"
        }
        for round_index in range(1, self.args.start_round):
            for variant in ORDERS[round_index - 1]:
                run_id = f"r{round_index}_{variant}"
                if run_id not in completed_runs:
                    raise RuntimeError(
                        f"Cannot start at round {self.args.start_round}: {run_id} is incomplete"
                    )

        previous_round_rows = [
            row for row in samples if row["round"] < self.args.start_round
        ]
        previous_elapsed = max(
            (row["elapsed_since_start_s"] for row in previous_round_rows),
            default=0.0,
        )
        resumed_round_rows = [
            row for row in samples if row["round"] >= self.args.start_round
        ]
        if (
            resumed_round_rows
            and previous_elapsed > 0
            and min(row["elapsed_since_start_s"] for row in resumed_round_rows)
            < previous_elapsed * 0.5
        ):
            for row in resumed_round_rows:
                row["elapsed_since_start_s"] = round(
                    row["elapsed_since_start_s"] + previous_elapsed, 3
                )
            saved_metadata.setdefault("resume_events", []).append(
                {
                    "resumed_at_utc": datetime.now(timezone.utc).isoformat(),
                    "start_round": self.args.start_round,
                    "discarded_incomplete_runs": sorted(
                        run_id
                        for run_id in by_run
                        if run_id not in completed_runs
                    ),
                    "elapsed_offset_s": previous_elapsed,
                    "note": "Elapsed clock continued from the prior complete rounds; downtime is excluded.",
                }
            )

        self.rows = [row for row in samples if row["run_id"] in completed_runs]
        self.elapsed_offset_s = max(
            (row["elapsed_since_start_s"] for row in self.rows), default=0.0
        )
        self.started = time.monotonic()
        incomplete_ids = [run_id for run_id in by_run if run_id not in completed_runs]
        kept_records = [records[0], *self.rows]
        output_path.write_text("\n".join(serialize_json(row) for row in kept_records) + "\n")
        print(
            f"RESUME: keeping {len(completed_runs)} complete runs; "
            f"discarding partial runs {incomplete_ids or 'none'}",
            flush=True,
        )
        return completed_runs

    def execute(self):
        self.inspect_device()
        output_path = Path(self.args.output).expanduser().resolve()
        output_path.parent.mkdir(parents=True, exist_ok=True)
        if self.args.resume:
            completed_runs = self.load_for_resume(output_path)
        else:
            completed_runs = set()
        self.start_fixture_server()
        self.configure_adb_forwarding()
        with output_path.open("a" if self.args.resume else "w") as output:
            self.output = output
            if not self.args.resume:
                output.write(serialize_json(self.metadata()) + "\n")
                output.flush()
            for round_index in range(self.args.start_round, self.args.repeats + 1):
                order = ORDERS[round_index - 1]
                print(f"ROUND {round_index}: {' → '.join(order)}", flush=True)
                for order_index, variant in enumerate(order, 1):
                    run_id = f"r{round_index}_{variant}"
                    if run_id in completed_runs:
                        print(f"SKIP completed {run_id}", flush=True)
                        continue
                    self.run_app(variant, round_index, order_index)
                    completed_runs.add(run_id)
            summary = self.summarize()
        summary_path = output_path.with_name(
            output_path.stem.replace("raw", "summary") + ".json"
        )
        summary_path.write_text(json.dumps(summary, indent=2) + "\n")
        print(f"RAW: {output_path}", flush=True)
        print(f"SUMMARY: {summary_path}", flush=True)
        return summary_path

    def cleanup(self):
        if self.forward_created:
            run(
                [self.adb, "-s", self.serial, "forward", "--remove", f"tcp:{CONTROL_PORT}"],
                check=False,
            )
        if self.reverse_created and self.server_port is not None:
            run(
                [
                    self.adb,
                    "-s",
                    self.serial,
                    "reverse",
                    "--remove",
                    f"tcp:{self.server_port}",
                ],
                check=False,
            )
        if self.server is not None:
            self.server.terminate()
            try:
                self.server.wait(timeout=3)
            except subprocess.TimeoutExpired:
                self.server.kill()
                self.server.wait()


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", default=os.environ.get("ANDROID_SERIAL", "emulator-5554"))
    parser.add_argument(
        "--output",
        default=str(MOBILE / "results" / "memory-raw.jsonl"),
    )
    parser.add_argument("--repeats", type=int, choices=(1, 2, 3), default=3)
    parser.add_argument("--start-round", type=int, choices=(1, 2, 3), default=1)
    parser.add_argument("--sample-interval", type=float, default=1.0)
    parser.add_argument("--before-seconds", type=float, default=15)
    parser.add_argument("--idle-seconds", type=float, default=20)
    parser.add_argument("--sequential-seconds", type=float, default=20)
    parser.add_argument("--concurrent-seconds", type=float, default=30)
    parser.add_argument("--after-search-seconds", type=float, default=20)
    parser.add_argument("--prolonged-seconds", type=float, default=180)
    parser.add_argument("--after-prolonged-seconds", type=float, default=15)
    parser.add_argument("--after-dispose-seconds", type=float, default=20)
    parser.add_argument("--skip-prepare", action="store_true")
    parser.add_argument("--skip-build", action="store_true")
    parser.add_argument("--resume", action="store_true")
    args = parser.parse_args()
    if args.repeats < 1:
        parser.error("--repeats must be at least one")
    if args.start_round > args.repeats:
        parser.error("--start-round cannot be greater than --repeats")
    if args.resume and not args.skip_build:
        parser.error("--resume requires --skip-build to preserve the recorded APKs")
    return args


def main():
    args = parse_args()
    experiment = AndroidMemoryRun(args)
    try:
        experiment.build_apps()
        summary = experiment.execute()
        print(json.loads(summary.read_text())["metadata"], flush=True)
    finally:
        experiment.cleanup()


if __name__ == "__main__":
    main()
