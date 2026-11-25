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

The runner will use five warmups and 30 recorded batches per case. Each batch records operation count, wall time, process CPU time, RSS before/peak/after, and per-operation latency samples. The report will retain raw JSONL, summarize median/p95/p99, and show bootstrap intervals across batches. Initialization is timed separately from process start. Processing-only runs parse already-loaded fixture bytes; loopback runs include HTTP request/response handling but no external network.

The workload uses sequential requests and concurrency levels 8 and 32, plus cache-hit and cache-bypass cases. Larger throughput runs are bounded to keep this experiment local and reproducible. Package install and build timings are repeated three times from clean disposable directories; benchmark runs are not allowed to publish artifacts.

## 📦 Evidence and limits

`fixtures/` contains the deterministic provider bodies and expected normalized response. `tests/` validates fixture shape, and both Architecture A and B have runnable contract prototypes for Dart/Flutter, Python, and JavaScript/TypeScript. See `architecture-a/README.md` and `architecture-b/README.md` for runners and harness limits. The benchmark runner, raw results, and `docs/architecture-comparison.md` are the remaining work.

Comparisons are within each language/ecosystem first. Cross-language rankings are descriptive because Dart VM, CPython, and Node.js have different runtime and package semantics. Current hosted CI pricing, when used in a cost scenario, must be sourced and clearly separated from measured local time.
