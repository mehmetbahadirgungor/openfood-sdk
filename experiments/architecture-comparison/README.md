# Architecture Comparison Protocol

Status: experimental, 2026-11-25. This directory compares the approved shared Rust core direction with independently implemented SDKs. It is not production SDK code and does not change the approved architecture.

## 🎯 Scope

The first comparison covers Dart/Flutter, Python, and JavaScript/TypeScript. Architecture A uses a shared Rust engine and the candidate bindings already exercised by the repository: Flutter Rust Bridge, PyO3, and NAPI-RS. Architecture B uses each ecosystem's own async runtime, HTTP client, model, provider registry, cache, and aggregation code. Both consume the same local mock server and JSON fixtures.

The benchmark suite exercises asynchronous HTTP, representative Open Food Facts and USDA response parsing, common data normalization, GTIN grouping that retains source records, bounded TTL caching, concurrent requests, dynamic registration/removal, custom asynchronous providers, cancellation, timeout, and typed errors. It must not contact provider services or require credentials.

The approved MVP still includes Rust, Dart/Flutter, Python, JavaScript/TypeScript, Swift, Kotlin/Java, and C#. Existing binding and packaging results in `docs/binding-packaging-poc.md` provide evidence for Architecture A across all seven ecosystems. This comparison adds functional/runtime measurements for the first three and an explicit uncertainty-adjusted model for the remaining ecosystems; it does not claim that three languages alone prove seven-language parity.

## ⚖️ Fairness rules

- Build both sides in release mode with equivalent optimization settings where the ecosystem exposes them.
- Use the exact same fixture bytes, local HTTP server behavior, cache capacity/TTL, timeout, concurrency pattern, and expected output.
- Run on one machine, record its OS/CPU/RAM and tool versions, perform warmups, and retain each raw sample.
- Keep network time local and deterministic. Report processing-only separately from loopback end-to-end measurements.
- Report prebuilt Architecture A consumption separately from producing its Rust bindings locally.
- Include clean consumer install/build steps and state which package or executable size each number represents.
- Count elapsed agent time only as observed execution time; estimate human effort separately and label assumptions.
- Do not use paid CI. CI duration and price are extrapolated from local builds and are not a bill or hosted-runner measurement.
- Do not infer portability from one Linux host. Carry forward the platform-specific PoC evidence and its unverified gaps.

## 📏 Practical significance thresholds

These thresholds are set before interpreting benchmark results. A measured difference below the threshold is treated as practically comparable unless it changes correctness or portability.

| Measure | Practical difference |
|---|---|
| Processing or loopback p95 latency | At least 10% and 0.10 ms, with a 95% interval excluding zero |
| Throughput | At least 10%, with no correctness or tail-latency regression |
| Idle/peak RSS | At least 10% and 2 MiB |
| CPU per operation | At least 10% |
| Initialization | At least 15% and 2 ms |
| Package / installed footprint / app size delta | At least 10% and 1 MiB; smaller changes are reported but not decisive |
| Install, consumer build, producer release, or CI duration | At least 15% and 10 seconds |
| Estimated long-term human effort | At least 15% and 100 hours over five years; smaller differences do not settle the decision |

Correctness and required-platform coverage are hard gates rather than score components. Latency, package size, build friction, portability, and change effort remain visible as separate trade-offs; no blended numerical score is used.

## 🧪 Benchmark procedure

The completed runner uses five warmups and 30 recorded batches per worker. Each worker runs as one process. Processing-only batches contain 50 operations; sequential loopback batches contain 20; concurrent batches contain exactly 8 or 32 queries, with two providers per query. The local mock server handles the same fixture responses for both architectures. The exact query count is bounded so concurrency does not unintentionally multiply the declared workload.

Raw JSONL records include the host/tool metadata, per-operation samples, batch elapsed and CPU time, and RSS observations. The summarizer reports median/p95/p99 values and 10,000 bootstrap replicates over the 30 within-process batches. These intervals do not represent between-process or between-host variation. Initialization is timed separately from process start and fixture reads. Processing-only parses loaded fixture content; loopback end-to-end includes HTTP and parsing but no external service.

The runtime comparison used one Linux x64 host and one run per worker, without counterbalanced order. At capture, available memory was about 6.4 GiB and free swap about 12 KiB. Repeat on a second host and counterbalance worker order before treating small performance margins as general. Install timings use three clean disposable installs. Producer timings are recorded in build-raw.jsonl; clean native builds and package steps were measured as recorded, not uniformly repeated three times. No paid CI was used.

## 📦 Evidence and limits

fixtures/ contains deterministic OFF and USDA response bodies and expected normalized results. tests/ validates fixture shape. Both Architecture A and B have runnable contracts for Dart/Flutter, Python, and JavaScript/TypeScript. See architecture-a/README.md and architecture-b/README.md for runners and binding/package limits.

The completed [comparative report](../../docs/architecture-comparison.md) contains all 12 requested metrics, the seven-ecosystem evidence matrix, maintenance probes, the assumption-based one/three/five-year cost model, and limitations. Raw files are in results/: benchmark-raw.jsonl, benchmark-summary.json, build-raw.jsonl, delivery-results.json, and maintenance-probes.json. The local benchmark runner is benchmarks/run_benchmarks.py; summarize_benchmarks.py derives the summary. These commands may overwrite the captured benchmark results:

    TMPDIR=/path/to/disk-backed-temp \
    ARCH_COMPARISON_TARGET_DIR=/path/to/persistent-cargo-targets \
    CARGO_BUILD_JOBS=2 \
    python3 experiments/architecture-comparison/benchmarks/run_benchmarks.py

    python3 experiments/architecture-comparison/benchmarks/summarize_benchmarks.py

The comparison is limited to three independent-language prototypes. Existing Architecture A platform evidence and its gaps remain recorded in docs/binding-packaging-poc.md. This experiment does not change the approved architecture.
