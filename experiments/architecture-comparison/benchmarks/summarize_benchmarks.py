#!/usr/bin/env python3
"""Summarize the retained JSONL samples with deterministic batch bootstrap intervals."""

import json
import random
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RESULTS = ROOT / "results"
BOOTSTRAPS = 10_000
SEED = 20261125


def quantile(values, fraction):
    ordered = sorted(values)
    if len(ordered) == 1:
        return ordered[0]
    position = (len(ordered) - 1) * fraction
    lower = int(position)
    upper = min(lower + 1, len(ordered) - 1)
    weight = position - lower
    return ordered[lower] * (1 - weight) + ordered[upper] * weight


def batch_groups(values, group_count):
    width = len(values) // group_count
    if width * group_count != len(values):
        raise ValueError(f"{len(values)} samples cannot be split into {group_count} batches")
    return [values[index * width : (index + 1) * width] for index in range(group_count)]


def bootstrap_stat(groups, statistic, rng):
    distribution = []
    for _ in range(BOOTSTRAPS):
        selected = [groups[rng.randrange(len(groups))] for _ in groups]
        distribution.append(statistic(selected))
    return [quantile(distribution, 0.025), quantile(distribution, 0.975)]


def flatten(groups):
    return [value for group in groups for value in group]


def summarize_latency(samples, key, per_batch_count, rng):
    groups = batch_groups(samples[key], 30)
    pooled = flatten(groups)
    output = {
        "samples": len(pooled),
        "median_ns": quantile(pooled, 0.5),
        "p95_ns": quantile(pooled, 0.95),
        "p99_ns": quantile(pooled, 0.99),
        "batch_bootstrap_95ci_p95_ns": bootstrap_stat(
            groups, lambda selected: quantile(flatten(selected), 0.95), rng
        ),
        "batch_samples_per_group": per_batch_count,
    }
    return output, groups


def summarize_worker(row, rng):
    result = row["result"]
    samples = result["samples"]
    process, process_groups = summarize_latency(samples, "process_ns", 50, rng)
    end_to_end, e2e_groups = summarize_latency(samples, "end_to_end_ns", 20, rng)
    concurrency = {}
    for level, batches in samples["concurrency"].items():
        rates = [batch["operations"] * 1e9 / batch["wall_ns"] for batch in batches]
        ci = bootstrap_stat([[rate] for rate in rates], lambda selected: quantile(flatten(selected), 0.5), rng)
        concurrency[level] = {
            "batches": len(rates),
            "operations_per_batch": batches[0]["operations"],
            "throughput_median_ops_s": quantile(rates, 0.5),
            "throughput_p95_ops_s": quantile(rates, 0.95),
            "throughput_median_batch_bootstrap_95ci_ops_s": ci,
        }
    op_counts = {
        "processing": 1500,
        "end_to_end": 600,
        **{
            f"c{level}": sum(batch["operations"] for batch in batches)
            for level, batches in samples["concurrency"].items()
        },
    }
    cpu_per_op = {
        "processing_ns_per_op": result["cpu_ns"]["processing_ns"] / op_counts["processing"],
        "end_to_end_ns_per_op": result["cpu_ns"]["end_to_end_ns"] / op_counts["end_to_end"],
        "c8_ns_per_op": result["cpu_ns"]["c8_ns"] / op_counts["c8"],
        "c32_ns_per_op": result["cpu_ns"]["c32_ns"] / op_counts["c32"],
    }
    return {
        "architecture": row["architecture"],
        "language": row["language"],
        "initialization": result["initialized"],
        "process_latency": process,
        "end_to_end_latency": end_to_end,
        "concurrent_throughput": concurrency,
        "cpu": {
            "total_worker_process_ns": result["cpu_ns"],
            "per_operation_ns": cpu_per_op,
        },
        "rss": {
            "idle_bytes": row["idle_rss_bytes_parent"],
            "peak_bytes": row["peak_rss_bytes_parent"],
            "after_bytes": row["rss_after_bytes_parent"],
        },
        "_groups": {"process": process_groups, "end_to_end": e2e_groups},
    }


def compare_latency(a_groups, b_groups, rng):
    def diff(selected):
        a, b = selected
        return quantile(flatten(a), 0.95) - quantile(flatten(b), 0.95)

    boot = []
    for _ in range(BOOTSTRAPS):
        a = [a_groups[rng.randrange(len(a_groups))] for _ in a_groups]
        b = [b_groups[rng.randrange(len(b_groups))] for _ in b_groups]
        boot.append(quantile(flatten(a), 0.95) - quantile(flatten(b), 0.95))
    return [quantile(boot, 0.025), quantile(boot, 0.975)]


def compare_throughput(a_batches, b_batches, rng):
    a_rates = [batch["operations"] * 1e9 / batch["wall_ns"] for batch in a_batches]
    b_rates = [batch["operations"] * 1e9 / batch["wall_ns"] for batch in b_batches]
    boot = []
    for _ in range(BOOTSTRAPS):
        a = [a_rates[rng.randrange(len(a_rates))] for _ in a_rates]
        b = [b_rates[rng.randrange(len(b_rates))] for _ in b_rates]
        boot.append(quantile(a, 0.5) - quantile(b, 0.5))
    return {
        "a_minus_b_ops_s_bootstrap_95ci": [
            quantile(boot, 0.025),
            quantile(boot, 0.975),
        ],
        "relative_change_a_vs_b_percent": (
            quantile(a_rates, 0.5) / quantile(b_rates, 0.5) - 1
        )
        * 100,
    }


def main():
    rows = [
        json.loads(line)
        for line in (RESULTS / "benchmark-raw.jsonl").read_text().splitlines()
        if line
    ]
    metadata = next(row for row in rows if row["row_type"] == "metadata")
    workers = [row for row in rows if row["row_type"] == "benchmark"]
    if {(row["architecture"], row["language"]) for row in workers} != {
        (architecture, language)
        for architecture in ("a", "b")
        for language in ("python", "javascript", "dart")
    }:
        raise ValueError("benchmark result rows are incomplete or duplicated")
    rng = random.Random(SEED)
    summaries = {
        f"{row['architecture']}-{row['language']}": summarize_worker(row, rng)
        for row in workers
    }
    comparisons = {}
    raw_by_pair = {(row["architecture"], row["language"]): row for row in workers}
    for language in ("python", "javascript", "dart"):
        a = summaries[f"a-{language}"]
        b = summaries[f"b-{language}"]
        comparisons[language] = {
            "end_to_end_p95_a_minus_b_ns_bootstrap_95ci": compare_latency(
                a["_groups"]["end_to_end"], b["_groups"]["end_to_end"], rng
            ),
            "process_p95_a_minus_b_ns_bootstrap_95ci": compare_latency(
                a["_groups"]["process"], b["_groups"]["process"], rng
            ),
            "end_to_end_p95_relative_change_a_vs_b_percent": (
                a["end_to_end_latency"]["p95_ns"] / b["end_to_end_latency"]["p95_ns"] - 1
            )
            * 100,
            "idle_rss_relative_change_a_vs_b_percent": (
                a["rss"]["idle_bytes"] / b["rss"]["idle_bytes"] - 1
            )
            * 100,
            "peak_rss_relative_change_a_vs_b_percent": (
                a["rss"]["peak_bytes"] / b["rss"]["peak_bytes"] - 1
            )
            * 100,
            "cpu_c32_relative_change_a_vs_b_percent": (
                a["cpu"]["per_operation_ns"]["c32_ns_per_op"]
                / b["cpu"]["per_operation_ns"]["c32_ns_per_op"]
                - 1
            )
            * 100,
            "concurrent_throughput": {
                level: compare_throughput(
                    raw_by_pair[("a", language)]["result"]["samples"]["concurrency"][level],
                    raw_by_pair[("b", language)]["result"]["samples"]["concurrency"][level],
                    rng,
                )
                for level in ("8", "32")
            },
        }
    for summary in summaries.values():
        del summary["_groups"]

    build_rows = [
        json.loads(line)
        for line in (RESULTS / "build-raw.jsonl").read_text().splitlines()
        if line
    ]
    summary = {
        "metadata": metadata,
        "bootstrap": {"replicates": BOOTSTRAPS, "seed": SEED, "unit": "within-process batch"},
        "workers": summaries,
        "a_minus_b_comparisons": comparisons,
        "build_measurements": build_rows,
    }
    path = RESULTS / "benchmark-summary.json"
    path.write_text(json.dumps(summary, indent=2) + "\n")
    for language in ("python", "javascript", "dart"):
        a = summaries[f"a-{language}"]
        b = summaries[f"b-{language}"]
        c = comparisons[language]
        print(
            f"{language}: p95 e2e A/B "
            f"{a['end_to_end_latency']['p95_ns'] / 1e6:.3f}/"
            f"{b['end_to_end_latency']['p95_ns'] / 1e6:.3f}ms "
            f"(A-B CI {c['end_to_end_p95_a_minus_b_ns_bootstrap_95ci'][0] / 1e6:.3f}.."
            f"{c['end_to_end_p95_a_minus_b_ns_bootstrap_95ci'][1] / 1e6:.3f}ms)"
        )
    print(f"Summary: {path}")


if __name__ == "__main__":
    main()
