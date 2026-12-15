#!/usr/bin/env python3
"""Retain a bounded log tail after a failed M12 job."""

import argparse
import hashlib
import json
import os
from pathlib import Path


LOG_LIMIT = 64 * 1024
ECOSYSTEMS = ("swift", "dart", "python", "javascript", "jvm", "dotnet")
PHASES = ("rust-msrv", "cargo", "notices", "swift-ios", *ECOSYSTEMS,
          *(f"{name}-packaging" for name in ECOSYSTEMS),
          "compatibility", "benchmark", "package-integrity", "toolchains")


def collect(source, destination):
    destination.mkdir(parents=True)
    files = [
        "bootstrap.txt",
        "native/phase-timings.tsv",
        "desktop/phase-timings.tsv",
        "desktop/toolchains.txt",
        "desktop/validation.log",
        "desktop/platform-benchmark.txt",
        "desktop-continuation/phase-timings.tsv",
        "desktop-continuation/toolchains.txt",
        "desktop-continuation/validation.log",
        "desktop-continuation/platform-benchmark.txt",
        "simulator/toolchains.txt",
        "simulator/validation.log",
        "simulator/flutter-ios-simulator-result.txt",
        "linux-arm64-dotnet/phase-timings.tsv",
        "linux-arm64-swift/phase-timings.tsv",
    ]
    for prefix in ("native", "desktop", "desktop-continuation", "simulator", "linux-arm64-dotnet", "linux-arm64-swift"):
        files.extend(f"{prefix}/logs/{phase}.txt" for phase in PHASES)
    retained = []
    seen = set()
    for name in files:
        path = source / name
        if path.is_symlink() or not path.is_file() or not path.resolve().is_relative_to(source.resolve()):
            continue
        with path.open("rb") as stream:
            stream.seek(max(0, path.stat().st_size - LOG_LIMIT))
            payload = stream.read(LOG_LIMIT)
        relative = name
        for prefix in ("native/", "desktop-continuation/", "desktop/", "simulator/", "linux-arm64-dotnet/", "linux-arm64-swift/"):
            if relative.startswith(prefix):
                relative = relative.removeprefix(prefix)
                break
        relative = relative.removeprefix("logs/")
        if relative in seen:
            continue
        seen.add(relative)
        target = destination / relative
        target.write_bytes(payload)
        retained.append(target)
    metadata = destination / "M12-DIAGNOSTICS.json"
    metadata.write_text(json.dumps({
        "classification": "failed-run diagnostics only",
        "validation_revision": os.environ.get("GITHUB_SHA") or os.environ.get("CM_COMMIT"),
        "run_id": os.environ.get("GITHUB_RUN_ID") or os.environ.get("CM_BUILD_ID"),
        "suite": os.environ.get("SUITE"),
        "log_tail_limit_bytes": LOG_LIMIT,
        "logs": [path.name for path in retained],
    }, indent=2) + "\n", encoding="utf-8", newline="\n")
    retained.append(metadata)
    sums = destination / "M12-DIAGNOSTIC-SHA256SUMS"
    sums.write_text("".join(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}\n"
                            for path in sorted(retained)), encoding="utf-8", newline="\n")
    print(f"Retained {len(retained) - 1} bounded diagnostic log tails")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    collect(args.source, args.destination)
