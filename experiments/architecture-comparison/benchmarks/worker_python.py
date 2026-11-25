#!/usr/bin/env python3
"""One isolated Python process for the comparative benchmark protocol."""

import asyncio
import importlib
import json
import os
import sys
import time
from pathlib import Path


WARMUPS = 5
BATCHES = 30
PROCESS_OPS = 50
SEQUENTIAL_OPS = 20
FIXTURES = Path(os.environ["FIXTURES_DIR"])


def rss_bytes():
    for line in Path("/proc/self/status").read_text().splitlines():
        if line.startswith("VmRSS:"):
            return int(line.split()[1]) * 1024
    return 0


def quantile(values, fraction):
    values = sorted(values)
    if len(values) == 1:
        return values[0]
    position = (len(values) - 1) * fraction
    lower = int(position)
    upper = min(lower + 1, len(values) - 1)
    weight = position - lower
    return values[lower] * (1 - weight) + values[upper] * weight


async def main():
    architecture = os.environ["ARCH"]
    if architecture == "b":
        sys.path.insert(0, os.environ["ARCH_B_PYTHON"])
        module_name = "sdk"
    else:
        module_name = "openfood_architecture_comparison_a"

    off_json = (FIXTURES / "off-apple.json").read_text(encoding="utf-8")
    usda_json = (FIXTURES / "usda-apple.json").read_text(encoding="utf-8")
    expected = [
        group for group in json.loads((FIXTURES / "expected-apple.json").read_text(encoding="utf-8"))["groups"]
        if group["gtin"] is not None
    ]
    t0 = time.perf_counter_ns()
    module = importlib.import_module(module_name)
    import_ns = time.perf_counter_ns() - t0
    t0 = time.perf_counter_ns()
    client = module.Client(os.environ["BASE_URL"], timeout_ms=3000, cache_ttl_ms=0)
    await client.__aenter__()
    init_ns = time.perf_counter_ns() - t0
    initialized = {
        "import_ns": import_ns,
        "client_init_ns": init_ns,
        "total_init_ns": import_ns + init_ns,
        "idle_rss_bytes": rss_bytes(),
    }
    print(json.dumps({"type": "ready", **initialized}), flush=True)
    if not sys.stdin.readline():
        raise RuntimeError("benchmark controller closed before the start signal")

    samples = {"process_ns": [], "end_to_end_ns": [], "concurrency": {}}
    cpu = {}

    def process_documents():
        value = module.process_documents(off_json, usda_json)
        groups = json.loads(value) if architecture == "a" else value
        if groups != expected:
            raise AssertionError("processing-only output differs from golden fixture")

    for _ in range(WARMUPS):
        process_documents()
    cpu["processing_before_ns"] = time.process_time_ns()
    for _batch in range(BATCHES):
        batch_start = time.perf_counter_ns()
        for _ in range(PROCESS_OPS):
            start = time.perf_counter_ns()
            process_documents()
            samples["process_ns"].append(time.perf_counter_ns() - start)
        samples.setdefault("process_batch_ns", []).append(time.perf_counter_ns() - batch_start)
    cpu["processing_ns"] = time.process_time_ns() - cpu.pop("processing_before_ns")

    async def search(query):
        result = await client.search(
            query,
            provider_ids=["off", "usda"],
            use_cache=False,
            timeout_ms=3000,
        )
        value = result.as_dict() if hasattr(result, "as_dict") else result
        if value["groups"] != expected:
            raise AssertionError("HTTP search output differs from golden fixture")
        return value

    for warmup in range(WARMUPS):
        await search(f"bench-{architecture}-warm-{warmup}")
    cpu["end_to_end_before_ns"] = time.process_time_ns()
    for batch in range(BATCHES):
        batch_start = time.perf_counter_ns()
        for index in range(SEQUENTIAL_OPS):
            start = time.perf_counter_ns()
            await search(f"bench-{architecture}-seq-{index}")
            samples["end_to_end_ns"].append(time.perf_counter_ns() - start)
        samples.setdefault("end_to_end_batch_ns", []).append(time.perf_counter_ns() - batch_start)
    cpu["end_to_end_ns"] = time.process_time_ns() - cpu.pop("end_to_end_before_ns")

    for concurrency in (8, 32):
        operations_per_batch = concurrency
        batches = []
        for warmup in range(WARMUPS):
            await asyncio.gather(*(
                search(f"bench-{architecture}-c{concurrency}-{index}")
                for index in range(operations_per_batch)
            ))
        cpu[f"c{concurrency}_before_ns"] = time.process_time_ns()
        for batch in range(BATCHES):
            queries = [f"bench-{architecture}-c{concurrency}-{index}" for index in range(operations_per_batch)]
            start = time.perf_counter_ns()
            await asyncio.gather(*(search(query) for query in queries))
            duration_ns = time.perf_counter_ns() - start
            batches.append({"wall_ns": duration_ns, "operations": operations_per_batch})
        cpu[f"c{concurrency}_ns"] = time.process_time_ns() - cpu.pop(f"c{concurrency}_before_ns")
        samples["concurrency"][str(concurrency)] = batches

    if architecture == "b":
        await client.close()
    print(json.dumps({
        "type": "result",
        "architecture": architecture,
        "language": "python",
        "initialized": initialized,
        "samples": samples,
        "cpu_ns": cpu,
        "sample_counts": {
            "process_operations": len(samples["process_ns"]),
            "end_to_end_operations": len(samples["end_to_end_ns"]),
            "concurrent_batches_per_level": BATCHES,
            "warmup_batches": WARMUPS,
        },
        "latency_summary_ns": {
            "process_median": quantile(samples["process_ns"], 0.50),
            "process_p95": quantile(samples["process_ns"], 0.95),
            "process_p99": quantile(samples["process_ns"], 0.99),
            "end_to_end_median": quantile(samples["end_to_end_ns"], 0.50),
            "end_to_end_p95": quantile(samples["end_to_end_ns"], 0.95),
            "end_to_end_p99": quantile(samples["end_to_end_ns"], 0.99),
        },
    }), flush=True)


if __name__ == "__main__":
    asyncio.run(main())
