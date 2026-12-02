# OpenFood SDK — Comparative Architecture Evaluation

**Evaluation date:** 2026-11-26
**Status:** Evidence review complete for the Linux x64 prototypes in Dart, Python, and JavaScript/TypeScript, with a focused Android 16 emulator memory follow-up. Physical-device memory remains unmeasured. The independent-implementation architecture has not been prototyped in four approved ecosystems.

## 🧭 Recommendation

**Retain Architecture A, the shared Rust core with language bindings, as the working default for the approved seven-ecosystem SDK. Do not treat this report as an automatic production architecture change.** The prototypes are experiments, not production SDKs.

The available evidence does not establish a substantial, sustainable overall advantage for seven independent implementations. In the three measured ecosystems, Architecture A has materially faster loopback p95 latency and higher throughput in five of six concurrency comparisons. It also uses less CPU per operation in JavaScript and Dart, and has lower peak RSS in Python and JavaScript. Architecture B has the simplest and smallest package artifacts, the quickest JavaScript and Dart initialization, and lower Dart memory use. Those are meaningful advantages for consumer ergonomics and constrained Dart deployments.

**Android Flutter follow-up:** the earlier standalone Linux Dart RSS gap does not carry over in the same direction to release Flutter apps. In the emulator comparison, B was about 1.9 MiB lower at idle after initialization, while A was about 13.5 MiB lower in PSS after a three-minute search workload and disposal. This supports A for memory-sensitive repeated searches in the measured emulator scenario; it is not physical-device evidence and does not change production architecture.

The cost model favors A after approximately 1.3 years in the base scenario because the assumed recurring work is lower when common behavior changes once. The first-year midpoint is nearly tied and slightly favors B. This is an assumption-based seven-ecosystem estimate, not observed engineering effort. It is not strong enough on its own to settle the choice.

A has the strongest existing cross-platform feasibility evidence in the repository, while B has no implementation evidence for Rust, Swift, Kotlin/Java, or C#. The platform coverage difference is an evidence gap, not proof that independent implementations cannot support those platforms. The current recommendation follows the approved criterion: prefer A while overall quality is broadly comparable, and revisit if a seven-language B pilot shows a repeatable net advantage.

## 🔬 Scope and comparable behavior

The experiment implements equivalent prototypes for Dart/Flutter, Python, and JavaScript/TypeScript:

- Asynchronous HTTP to a deterministic local mock server, with OFF and USDA fixture parsing.
- Common food/nutrient normalization, GTIN grouping, deduplication, and retention of source records.
- Bounded TTL caching and sequential/concurrent searches.
- Dynamic provider registration and removal, custom asynchronous providers, and instance isolation.
- Cancellation, timeout, partial provider failure, and typed errors.

Both sides use the same fixture bytes, local server behavior, expected normalized result, and contract scenarios. A fourth process-only operation was added to both prototype sides for benchmarked fixture parsing/aggregation without HTTP. It is exposed by the prototypes for the experiment; it is not a production API decision.

The runnable contract suites exercise the three prototype ecosystems. Maintenance probes additionally exercise a shared Rust-core test plus Python, JavaScript, and Dart B checks. These checks support functional equivalence for the measured slice, not complete API parity across all seven ecosystems.

### 🧰 Measurement method

- Host: Arch Linux x86_64, AMD Ryzen 5 5600H, 15.0 GiB RAM, 6.4 GiB available at capture. Python 3.14.10, Node 22.23.1, Dart 3.15.0-122.0.dev, FRB codegen 2.13.0.
- Five warm-up batches and 30 measured batches per worker. Processing-only uses 50 operations per batch; sequential end-to-end uses 20; concurrent throughput uses exactly 8 or 32 queries per batch, with two providers per query.
- End-to-end latency includes loopback HTTP and response parsing but no external network. Processing-only uses already-loaded fixture content. The server is local and bounded.
- CPU is worker-process CPU time divided by workload operations. RSS is sampled from Linux process status at 5 ms intervals; short peaks may be missed. Initialization includes import/load and client construction but excludes process startup and fixture reads.
- Each worker ran as one process. A/B order was Python B→A, JavaScript A→B, Dart B→A. There was no counterbalanced repeat across fresh processes or a second host.
- The 95% bootstrap intervals use 10,000 resamples of the 30 within-process batches (seed 20261125). They describe batch-to-batch variation on this run; they do not capture host, process, or run-order variability.
- The machine reported 12 KiB of free swap at capture. Memory pressure or prior swapping may affect absolute timing and RSS. Treat cross-run and cross-machine generalization as unverified.
- Deep equality and shape assertions are included in the measured operations. No hosted or paid CI was used.

Practical significance thresholds were set in the protocol before interpreting results. A p95 latency difference needs both 10% and 0.10 ms, with an interval excluding zero; throughput needs 10%; RSS needs 10% and 2 MiB; CPU needs 10%; initialization needs 15% and 2 ms; artifact size needs 10% and 1 MiB; install/build duration needs 15% and 10 seconds; and five-year estimated human effort needs 15% and 100 hours. Correctness and approved-platform coverage are gates. There is no blended score.

## 📊 Runtime results

Latency values are milliseconds. Each pair ran on the same host, fixture, and protocol. End-to-end p95 A−B bootstrap intervals are based on within-process batches.

### 1. End-to-end latency

| Ecosystem | Architecture | Median | p95 | p99 |
|---|---:|---:|---:|---:|
| Python | A | 0.8274 | 1.0668 | 1.3963 |
| Python | B | 1.0894 | 1.2029 | 1.2863 |
| JavaScript | A | 0.7655 | 1.2415 | 1.6149 |
| JavaScript | B | 1.3935 | 2.0285 | 3.0820 |
| Dart | A | 0.8280 | 0.9400 | 1.0101 |
| Dart | B | 0.9865 | 1.4382 | 1.8672 |

| Ecosystem | A−B p95 | 95% batch bootstrap interval | Relative p95 change |
|---|---:|---:|---:|
| Python | −0.1361 ms | −0.2132 to −0.0997 ms | A lower by 11.3% |
| JavaScript | −0.7870 ms | −0.9906 to −0.5526 ms | A lower by 38.8% |
| Dart | −0.4982 ms | −0.7089 to −0.2890 ms | A lower by 34.7% |

All three point estimates pass the preset latency threshold and each interval excludes zero. The Python margin is smallest. Python A has a higher p99 than B (1.3963 vs 1.2863 ms), while A has a lower p99 in JavaScript and Dart. Single-process, non-counterbalanced runs limit how confidently these results can be generalized.

### 2. Processing-only latency

| Ecosystem | Architecture | Median | p95 | p99 |
|---|---:|---:|---:|---:|
| Python | A | 0.0191 | 0.0204 | 0.0300 |
| Python | B | 0.0223 | 0.0246 | 0.0335 |
| JavaScript | A | 0.0228 | 0.0409 | 0.0806 |
| JavaScript | B | 0.0190 | 0.0367 | 0.1623 |
| Dart | A | 0.0400 | 0.1330 | 0.3981 |
| Dart | B | 0.0335 | 0.2151 | 0.3815 |

A−B p95 differences are −0.0042 ms for Python, +0.0042 ms for JavaScript, and −0.0821 ms for Dart. None reaches the 0.10 ms absolute threshold; processing is practically comparable by the preset rule. For Python, this is not a parser-only comparison: A serializes results through the binding boundary while B returns native Python data, so the measurement includes different marshalling paths despite equivalent checked output.

### 3. Concurrent throughput

Median completed searches per second; bootstrap intervals below are for the A−B throughput difference.

| Ecosystem | 8 concurrent A / B | A−B 95% interval | 32 concurrent A / B | A−B 95% interval |
|---|---:|---:|---:|---:|
| Python | 1,457 / 1,141 (+27.7%) | +266 to +344 | 1,518 / 1,253 (+21.1%) | +245 to +287 |
| JavaScript | 1,543 / 1,055 (+46.3%) | +453 to +552 | 1,557 / 1,197 (+30.1%) | +307 to +380 |
| Dart | 1,558 / 1,223 (+27.4%) | +200 to +413 | 1,609 / 1,502 (+7.1%) | +91 to +126 |

Five of six point differences exceed the 10% threshold. Dart at concurrency 32 does not. Its interval excludes zero, but the measured 7.1% difference is below the preset practical threshold. The workload is a small local loopback fixture, not a production throughput forecast.

### 4. Memory, 5. CPU, and 6. Initialization

Memory is process RSS in MiB; CPU is milliseconds of worker CPU per completed query at concurrency 32.

| Ecosystem | Idle RSS A / B | Peak RSS A / B | CPU/op A / B | Init A / B |
|---|---:|---:|---:|---:|
| Python | 24.4 / 39.1 | 30.7 / 41.4 | 0.6886 / 0.7271 | 42.4 / 115.0 ms |
| JavaScript | 55.0 / 51.0 | 70.0 / 142.5 | 0.6008 / 1.2122 | 13.2 / 0.8 ms |
| Dart | 329.8 / 198.6 | 330.0 / 269.3 | 0.6562 / 0.8125 | 30.7 / 6.9 ms |

A has clearly lower peak RSS in Python and JavaScript, while B uses less in Dart. Dart's measured baseline is dominated by its runtime. A uses materially less CPU per query in JavaScript (50.4%) and Dart (19.2%); Python's 5.3% reduction is below threshold. Python A initializes 72.6 ms faster. B initializes 12.4 ms faster in JavaScript and 23.7 ms faster in Dart. Those JavaScript and Dart differences pass the initialization threshold. The relative magnitude for Node B is large because its measured initialization was under one millisecond.

## 📦 Distribution and build results

### 7. Download and installed package footprint

| Ecosystem | A download/staged size | A installed | B download/staged size | B installed |
|---|---:|---:|---:|---:|
| JavaScript | 2,910,033 B tarball | 7,729,785 B | 3,336 B tarball | 10,183 B |
| Python | 2,967,648 B wheel | 7,896,842 B | 4,279 B wheel | SDK 31,043 B; SDK plus runtime dependencies 12,387,759 B |
| Dart | 2,905,027 B staged compressed payload | native library 7,900,264 B plus 66,095 B generated binding source | 4,039 B staged compressed payload | source 12,958 B |

A ships a substantial native payload, but B's Python wheel omits dependencies that the consumer must also install. The Python B dependency tree includes aiohttp and its pinned transitive runtime packages. Dart figures are a staged Linux x64 estimate for A, not a published package, and compare different payload forms. The small B artifacts are a clear packaging advantage, but the staging figures are not equivalent cross-platform release packages.

### 8. Consumer application binary size increase

Measured only for the Dart AOT executable consumer:

| Consumer | Executable | Native SDK library | Combined deployable |
|---|---:|---:|---:|
| A | 6,704,520 B | 7,900,264 B | 14,604,784 B |
| B | 6,719,704 B | — | 6,719,704 B |

A's measured deployable is 7,885,080 B larger. This Linux x64 fixture does not measure Flutter APK/IPA size, dead stripping, compression, or shared-library reuse across multiple applications.

### 9. SDK installation time

Median of three clean local installs:

| Ecosystem | A | B | Notes |
|---|---:|---:|---|
| JavaScript | 367 ms | 249 ms | A staged native npm package; B source-only npm package |
| Python | 341 ms | 669 ms | B installs aiohttp and its dependency tree |
| Dart | About 680 ms for A pub get | Not measured | A timing excludes producer build and consumer compile |

Each reported median comes from three repeated clean disposable installs. These durations are far below the 10-second practical threshold; the larger relative differences do not cross the absolute duration criterion.

### 10. Consumer build time

Dart consumer AOT executable build was 1.623 s cold and 1.555 s on a repeat for A; B was 1.376 s cold and 1.387 s on a repeat. Dart's exe compilation has no incremental mode in this probe, so the repeat is another full build, not an incremental build. The gap is under 10 seconds and is not practically significant by the preset rule.

Python and JavaScript do not have a consumer compilation step in the exercised SDK usage, so application-level builds were not meaningfully measured. Consumer builds for the other four ecosystems are outside this B prototype phase.

### 11. SDK producer build and release time

These are local elapsed-time samples, not hosted CI or developer labor.

| Producer | A | B |
|---|---:|---:|
| JavaScript | 70.7–75.5 s clean native build | 0.24–0.25 s source tarball |
| Python | 70.4–75.7 s clean native wheel build | 0.69–1.04 s pure wheel build |
| Dart | 14.2–17.3 s template creation + 36.7–40.5 s FRB codegen + 71.3–74.0 s native release build; about 122–132 s total | No native producer build |

A's producer path incurs real release engineering overhead. B's prototype packaging is markedly simpler on the measured host. A Dart's included duration combines generation and release build; it is not a repeated average of three full clean producer builds. Target caches and Cargo work were constrained to two jobs to avoid local resource exhaustion.

### 12. CI/CD time and estimated monetary cost

No paid CI was used. A rough Linux-only estimate for the three prototype jobs assigns A two billable minutes for Node, two for Python, and three for Dart; B one per ecosystem. The estimate is 7 billed runner-minutes for the A matrix and 3 for B; jobs may run in parallel, so this is not matrix wall-clock duration. At the current GitHub standard private Linux rate of $0.006 per minute, this is approximately $0.042 per A matrix and $0.018 per B matrix. This uses whole-minute billing and a small workflow estimate extrapolated from local steps; it is not measured hosted-runner time. Public standard runners may be free, and included minutes or repository billing terms can change the cash cost. See [Actions runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing) and [GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions).

At 12, 120, and 480 full runs per year respectively, estimated cash CI cost over 1/3/5 years is:

| Architecture | 12 runs/year | 120 runs/year | 480 runs/year |
|---|---:|---:|---:|
| A | $0.50 / $1.51 / $2.52 | $5.04 / $15.12 / $25.20 | $20.16 / $60.48 / $100.80 |
| B | $0.22 / $0.65 / $1.08 | $2.16 / $6.48 / $10.80 | $8.64 / $25.92 / $43.20 |

This estimates only the three prototypes on Linux. A seven-language matrix, macOS/Windows/Android runners, caches, workflow structure, or current billing allocation could change it. Human engineering dominates these infrastructure amounts.

## 🛠️ Maintainability and change experiments

The probes were made in disposable source copies. They time test/check execution, not the engineering effort required to design or implement the change.

| Change | A implementation files | B implementation files | Checks and observed duration |
|---|---:|---:|---|
| Normalize GTIN by accepting spaces/hyphens | Rust core | Python, JavaScript, Dart (3) | 4 checks; 3.04 s total |
| Add sourceVersion to the common model | Rust core plus A TypeScript declaration | Python, JavaScript, Dart plus B TypeScript declaration (5) | 4 checks; 2.98 s total |
| Fix duplicate-brand handling, preserving first-seen order | Rust core | Python, JavaScript, Dart (3) | 4 checks; 3.11 s total |
| Add process-only document processing operation to the prototype API | Shared Rust core and A binding/wrapper files (10 A files in the working diff) | 3 SDK source files and their contracts (6 B files in the working diff) | Contract assertions included in the six benchmark workers |

The first three changes ran one Rust-core test command and one check for each B runtime. Wall durations are dominated by test launch and cached compilation; do not read them as hours saved. The API-operation file counts reflect this particular prototype wiring and its wrappers/contracts, not a mature production release change.

Provider extensibility is covered by contract tests for asynchronous custom-provider registration, search, removal, and instance isolation. A separate new built-in provider endpoint/parser was not implemented in this phase. Therefore the common custom-provider path is demonstrated, but the relative cost of adding and maintaining a new built-in provider is not observed. Provider integration effort appears only as an explicit cost-model assumption.

Other qualitative trade-offs:

- **Logic duplication:** A centralizes parsing, normalization, grouping, cache, and shared behavior. B repeats these across all seven target SDKs, which can preserve local idioms but requires change propagation and parity discipline.
- **Test duplication:** B needs repeated behavioral tests and shared test vectors in each ecosystem. A still needs binding/packaging contract tests per language, in addition to Rust-core tests.
- **Binding and packaging:** A adds code generation, native toolchains, ABI/runtime packaging, and platform-specific release work. B uses ordinary SDK package formats but has seven implementation and release paths.
- **Consumer experience:** B's small source packages and language-native behavior are easier to inspect and install in the measured packages. A can remove Rust from consumer build PATH when prebuilt artifacts are published, as demonstrated by the wider PoC, but the binary payload remains.
- **Debugging and reliability:** A concentrates semantic bugs in one core, but requires tracing across a binding boundary and managing native callbacks/lifetimes. B avoids the native boundary but can drift semantically and may fix the same defect several times.
- **Dependencies and security:** A increases native build supply-chain and ABI responsibilities. B reduces native packaging but increases the count of runtime dependency trees and duplicated parsers to review. No vulnerability-rate comparison was measured.
- **Maintenance effort:** The probes show fewer implementation files for A for these common changes. They do not measure review complexity, release incidents, contributor onboarding, or real developer time.

## 🌐 Approved ecosystem and portability evidence

The approved scope remains all seven ecosystems. A has broad prior proof-of-concept results recorded in [binding-packaging-poc.md](binding-packaging-poc.md); those tests are not a fully uniform production support certification. B was built and measured only for the first three ecosystems on Linux x64.

| Ecosystem | Architecture A repository evidence | Architecture B comparison evidence |
|---|---|---|
| Rust | Native core, direct loading, and provider crate experiments on multiple desktop targets; Android x64 and native physical ARM64 passed; standalone Rust iOS simulator passed | Not implemented |
| Dart/Flutter | Linux binding prototype; broader PoC includes desktop, browser, and Android evidence. Flutter source-built and prebuilt Rust-free iOS simulator gates passed; physical-device Flutter validation remains deferred | Independent SDK contract and benchmarks on Linux x64 only |
| Python | PyO3 package consumer probes on Linux, Windows, and macOS x64/ARM64 | Independent SDK contract, wheel, and benchmarks on Linux x64 only |
| JavaScript/TypeScript | NAPI package consumer probes on Linux, Windows, and macOS x64/ARM64 | Independent SDK contract, npm package, and benchmarks on Linux x64 only |
| Swift | macOS ARM64/x64 and iOS simulator evidence using the Swift 5 compatibility module with a Swift 6 consumer; strict generated Swift 6 code currently fails; physical iOS is deferred | Not implemented |
| Kotlin/Java | Desktop Linux/Windows/macOS plus Android x64 and translated ARM64 evidence; physical Android ARM64 is deferred | Not implemented |
| C# | .NET binding/package evidence on Linux, Windows, and macOS x64/ARM64 | Not implemented |

The initial standalone Rust iOS and Flutter iOS jobs encountered setup blockers. Subsequent POC-007 runs passed both simulator gates and the prebuilt Flutter iOS gate, as recorded in the [final acceptance matrix](binding-packaging-poc.md). Native Intel macOS Dart validation also passed on December 1, 2026. Physical iOS and production release-candidate checks remain open. These later acceptance results update portability evidence only; the original comparative benchmark measurements remain unchanged. B has not demonstrated parity for the remaining four ecosystems or any non-Linux target. Do not infer that B cannot support them; treat the absence as a material evidence gap. Existing A evidence likewise does not remove the need for release-specific validation.

## 💰 Long-term cost model

This model is a planning aid, not measured human effort. It uses a $100 loaded engineering hour, excludes sunk work in the existing PoCs, and assumes a greenfield implementation across the approved seven ecosystems. Setup midpoint is A 750 hours (range 600–900) and B 675 hours (range 500–850). B starts with a lower assumed setup because its packaging and language idioms are conventional; the model does not assume that A's existing PoC work is free.

Recurring assumptions per change/release:

| Work item | A hours | B hours |
|---|---:|---:|
| Integrate one provider/API source | 4–12 | 14–42 (2–6 hours in each of seven SDKs) |
| Common model, normalization, or shared bug change | 6–18 | 21–56 (3–8 hours in each of seven SDKs) |
| Release all target SDKs once | 2–6 | 6–14 |

Three change-rate scenarios were modeled:

| Scenario | Provider integrations/year | Common changes/year | Full releases/year | CI runs/year |
|---|---:|---:|---:|---:|
| Slow | 1 | 1 | 2 | 12 |
| Base | 4 | 3 | 4 | 120 |
| Fast | 12 | 8 | 12 | 480 |

Midpoint estimated total cost, including the small Linux CI amounts above, in thousands of USD:

| Scenario and architecture | Year 1 | Year 3 | Year 5 |
|---|---:|---:|---:|
| Slow — A | $77.8k | $83.4k | $89.0k |
| Slow — B | $76.2k | $93.5k | $110.8k |
| Base — A | $83.4k | $100.2k | $117.0k |
| Base — B | $94.3k | $147.8k | $201.3k |
| Fast — A | $99.0k | $147.0k | $195.0k |
| Fast — B | $143.9k | $296.7k | $449.5k |

The base-case midpoint is nearly tied in year one, with B lower by about $1.6k, and favors A by about $47.6k at year five. At the assumed base recurrence, the midpoint model crosses in favor of A after roughly 1.3 years. In the slow scenario, A's setup premium is not recovered by year one, but the midpoint favors A by year three. These figures mainly reflect different setup and recurring change assumptions; CI is negligible.

Sensitivity is wide. Ignoring CI, the low-to-high human-cost estimates at years 1/3/5 are:

| Scenario | A low–high | B low–high |
|---|---:|---:|
| Slow | $61.4–94.2k / $64.2–102.6k / $67.0–111.0k | $54.7–97.6k / $64.1–122.8k / $73.5–148.0k |
| Base | $64.2–102.6k / $72.6–127.8k / $81.0–153.0k | $64.3–124.2k / $92.9–202.6k / $121.5–281.0k |
| Fast | $72.0–126.0k / $96.0–198.0k / $120.0–270.0k | $90.8–197.0k / $172.4–421.0k / $254.0–645.0k |

These are formula endpoints formed by combining the low or high setup and per-change assumptions; they are not statistical confidence intervals. The model is most sensitive to the real rate of common changes, the engineering work needed to ship each native binding, and the assumption that a repeated B change costs 2–8 hours per ecosystem. A measured seven-ecosystem pilot and time logging on real changes would improve the estimate.

## ⚠️ Risks, limits, and decision triggers

- The runtime measurements cover one Linux x64 host and one process run per worker. The recorded host had nearly exhausted swap. Independent-host and counterbalanced repeats are needed before using the precise margins for capacity planning.
- B's measured builds and artifacts are simpler, but only on Linux x64 in three ecosystems. The cost model does not include the additional setup and packaging unknowns for B in Rust, Swift, Kotlin/Java, and C#.
- A's native size, build toolchain, generated bindings, ABI compatibility, and release matrix are ongoing costs. The consumer metrics here do not measure Flutter mobile application size or all platform combinations.
- The B Dart dependency package figure distinguishes its SDK wheel/package from the installed dependency tree. A's staged Dart payload is not a published Dart package, so those sizes are directional.
- User-visible debugging quality, contributor experience, upgrade work, and vulnerability exposure were not measured by controlled experiments.
- The cost model must not be mistaken for an observed savings result. Setup ranges overlap; the midpoint advantage for A appears only when recurring common change work is frequent enough.

Reopen the recommendation if (1) a B pilot implements the remaining four ecosystems and passes equivalent contracts and approved-platform requirements, (2) repeated changes show materially lower total engineering effort for B including parity/review/release work, or (3) production evidence shows the native boundary creates unacceptable startup, memory, binary-size, reliability, or platform limits. Include a second-host, counterbalanced runtime run before drawing a performance-based reversal.

## 📱 Focused Android Flutter memory follow-up

This follow-up measures the three release Flutter applications requested for the mobile memory question. It reuses the existing [Architecture A Rust core](../experiments/architecture-comparison/architecture-a/rust-core/src/lib.rs) and [Architecture B Dart SDK](../experiments/architecture-comparison/architecture-b/dart/sdk.dart); it does not change production architecture.

### 🧪 Test setup

- Three apps used the same Flutter screen, control socket, package ID, fixture responses, and search schedule. Baseline had no SDK implementation; A used the shared Rust core through Flutter Rust Bridge; B used the pure Dart SDK.
- Builds were **release mode** and targeted `android-x64`. The runner verified the installed builds were not debuggable, uninstalled each app between runs, and sampled fresh application processes.
- Device: `Pixel_9_Pro` AVD, Android 16 / API 36, x86_64, four online CPUs. The guest reported `MemTotal: 4,008,616 kB` (about 3.82 GiB); the emulator raised its effective RAM to 4 GiB at startup. This is an **emulator-only** result. No physical Android device was measured.
- The emulator order was counterbalanced: round 1 baseline → A → B; round 2 A → B → baseline; round 3 B → baseline → A. The AVD was restarted after the measurement process stopped during a partial round-three B run. The saved device fingerprint matched; the partial B run was discarded and B, baseline, and A were rerun in fresh processes. The raw metadata records this recovery.
- Each run sampled once per second: 15 seconds before initialization; 20 seconds idle after initialization; 20 seconds sequential search; 30 seconds at eight concurrent searches; 20 seconds after searches; 180 seconds of sustained four-way searches; 15 seconds after sustained use; and 20 seconds idle after SDK disposal. The baseline waited through the same windows without making SDK calls.
- The sequential phase reused 12 query strings with cache enabled; the concurrent phase used one repeated query with cache disabled; sustained use used unique queries with cache enabled. Both SDKs used a 128-entry, ten-minute cache and the same OFF/USDA fixtures served locally through `adb reverse`.
- Android `dumpsys meminfo` supplied total PSS, RSS, Private Dirty/Clean, SwapPss, and Heap Alloc fields. The runner also recorded the `Native Heap` row and read thread counts from the app's `/proc/self/status`. Private memory below is Private Dirty + Private Clean. Values are MiB (1 MiB = 1,024 KiB), rounded to two decimals.
- All nine completed app runs recorded zero search errors. No paid CI was used.

### 📊 Android process PSS

The table shows PSS medians across three fresh processes. Deltas are paired by round against that round's baseline; ranges are the minimum and maximum paired deltas. For the concurrent row, the absolute value and delta use each process's peak sample in that phase.

| Phase | Baseline PSS | A PSS | A Δ vs baseline | B PSS | B Δ vs baseline |
|---|---:|---:|---:|---:|---:|
| Before SDK initialization | 58.64 | 58.63 | −0.69 [−0.75, +0.15] | 59.71 | +0.54 [−0.42, +1.18] |
| Immediately after initialization | 58.76 | 61.63 | +2.25 [+2.14, +3.11] | 59.83 | +0.54 [−0.42, +1.20] |
| Idle after initialization | 59.11 | 62.05 | +2.25 [+2.22, +3.12] | 60.17 | +0.55 [−0.47, +1.19] |
| Sequential searches | 59.76 | 63.96 | +3.56 [+3.47, +4.34] | 62.81 | +2.41 [+1.44, +3.17] |
| Eight-way concurrent peak | 60.97 | 70.70 | +9.86 [+8.95, +11.03] | 69.51 | +7.88 [+7.02, +8.67] |
| Idle after searches | 61.36 | 70.59 | +9.41 [+8.57, +10.71] | 69.50 | +7.53 [+6.63, +8.31] |
| During 180-second repeated use | 64.55 | 73.00 | +7.85 [+7.79, +8.74] | 83.17 | +17.95 [+17.75, +19.52] |
| After repeated use | 67.09 | 73.07 | +5.97 [+5.96, +5.98] | 86.48 | +19.88 [+18.16, +19.99] |
| Immediately after disposal | 67.09 | 73.00 | +5.91 [+5.71, +6.04] | 86.47 | +19.63 [+18.17, +19.99] |
| 20 seconds idle after disposal | 67.09 | 73.00 | +5.91 [+5.40, +6.04] | 86.49 | +19.33 [+18.18, +20.01] |

The Android result does not reproduce the standalone Linux Dart RSS gap above. That earlier run showed idle RSS of 329.8 MiB for A and 198.6 MiB for B. In these release Flutter apps, the post-disposal RSS medians were 198.4 MiB for A and 212.3 MiB for B, with PSS of 73.0 and 86.5 MiB respectively. A's idle-after-initialization PSS was only 1.88 MiB above B's; after sustained use, A was 10.16 MiB below B, and after disposal it was 13.50 MiB below B.

### 🧮 RSS, private memory, swap, and native heap

These are paired deltas relative to the same-round baseline. RSS and private memory are process-wide; native heap allocation is from the Android `Native Heap` row.

| Phase | RSS Δ A / B | Private Δ A / B | Native Heap Alloc Δ A / B | SwapPss Δ A / B |
|---|---:|---:|---:|---:|
| After initialization | +2.19 / +0.46 | +2.26 / +0.50 | −0.91 / +0.03 | 0.00 / 0.00 |
| Eight-way concurrent peak | +9.84 / +7.86 | +9.87 / +7.90 | −0.15 / −0.04 | 0.00 / 0.00 |
| During sustained use | +7.78 / +17.94 | +7.85 / +17.98 | −0.23 / +0.03 | 0.00 / 0.00 |
| 20 seconds after disposal | +5.69 / +19.23 | +5.81 / +19.35 | −0.94 / +0.18 | 0.00 / 0.00 |

SwapPss stayed near 0.05 MiB in the absolute samples (at most 54 KiB); the paired deltas round to 0.00 MiB. A did not show additional Android native-heap allocation over baseline after disposal. Its RSS/PSS difference therefore is not evidence of a growing Rust allocator heap.

### 📈 Growth during repeated use

Growth is the difference between the median of the first 15 and last 15 one-second PSS samples in each 180-second sustained phase. The baseline itself rose by 4.55 MiB over that window, so the second value shows each SDK's paired growth after subtracting its round's baseline growth.

| App | Raw PSS growth | Growth vs baseline |
|---|---:|---:|
| Baseline | +4.55 MiB [ +4.49, +5.02 ] | — |
| Architecture A | +2.29 MiB [ +0.33, +2.46 ] | −2.57 MiB [ −4.22, −2.20 ] |
| Architecture B | +17.29 MiB [ +15.41, +18.13 ] | +12.26 MiB [ +10.92, +13.58 ] |

The no-SDK control also grew during repeated one-second control snapshots. The phase-paired deltas account for this common probe/app warm-up rather than attributing the full raw growth to an SDK.

The measured number of completed searches is useful context for this time-based load. Sequential runs completed 57 searches in both SDKs. In the 30-second concurrent phase, A completed 280–336 searches (median 328) and B 1,888–2,104 (median 1,888). In sustained use, A completed 1,816–1,972 (median 1,948) and B 2,772–2,784 (median 2,784). The concurrent and sustained phases matched duration, concurrency, and query policy, not completed-operation count; the memory figures describe each SDK under the same timed, saturating load and are not a per-operation comparison.

### 🔍 Causes and optimization decision

- **Flutter Rust Bridge and worker threads:** the app had a median of 28 threads before initialization. A rose to 36 after initialization, and remained eight threads above baseline after disposal; B stayed near baseline. On this four-core AVD, FRB 2.13's default `SimpleAsyncRuntime` creates a Tokio multi-thread runtime, while its default `SimpleThreadPool` also creates a four-thread pool. The observed eight-thread increase matches those two default pools. `dumpsys` does not separate their individual stack pages from the Rust library/runtime mappings.
- **Allocator and connection pools:** the Rust prototype uses the default system allocator, not a custom allocator. `CoreClient` owns a shared `reqwest::Client`; disposing the opaque Rust client drops the client/cache and its pool. The Dart prototype closes its `HttpClient` and clears the SDK reference. The measured native heap allocation after A disposal was 0.94 MiB below baseline; connection pools and Rust allocation were not the source of A's retained process PSS.
- **Caches and serialization:** both implementations used the same 128-entry cache limit. A stores typed results in its Rust LRU, serializes each result to a string across FRB, and decodes it in Dart. B stores Dart maps and deep-copies cached results through `jsonEncode`/`jsonDecode`. The B process retained a higher PSS after the client was closed, while its Android Native Heap Alloc stayed near baseline. This is consistent with Dart-managed allocation/heap high-water after repeated map and JSON churn; these measurements do not prove that live cache entries account for the retained pages. The cache is bounded, so the run is not evidence of an unbounded cache leak.
- **Decision:** no Rust prototype optimization was made. A's paired idle-after-initialization PSS cost was 2.25 MiB over baseline and 1.88 MiB over B. Its concurrent PSS peak was about 1.19 MiB higher than B's, but A was lower by 10.16 MiB during sustained use and 13.50 MiB after disposal. The eight persistent bridge/runtime threads are measurable, but their total PSS effect is modest compared with B's retained workload memory. There was no substantial Rust-specific memory penalty to justify changing the prototype and repeating the full run.

**Mobile recommendation:** for this emulator workload, choose A when repeated-search memory and post-use footprint are the priority. B is slightly lighter at idle after initialization and has more completed operations in the timed concurrent/sustained phases, but it retained more PSS after sustained use and disposal. Treat this as emulator evidence only; no physical device or ARM64 handset was measured.

### ▶️ Reproduce the mobile run

From the repository root, with Flutter, Rust, `flutter_rust_bridge_codegen`, Android SDK, and the `Pixel_9_Pro` x86_64 AVD available and booted:

    ANDROID_HOME=/path/to/Android/Sdk \
    ANDROID_SDK_ROOT=/path/to/Android/Sdk \
    ANDROID_SERIAL=emulator-5554 \
    python3 experiments/architecture-comparison/mobile-memory/run_android_memory.py \
      --output experiments/architecture-comparison/mobile-memory/results/memory-raw.jsonl

The default command generates all three apps, builds release APKs, starts the local fixture server, alternates the three orders over three rounds, captures raw samples, and writes the summary. The saved APK SHA-256 values and device metadata are in the first JSONL record.

The actual resumed final round was run with:

    python3 experiments/architecture-comparison/mobile-memory/run_android_memory.py \
      --skip-prepare --skip-build --resume --start-round 3 --repeats 3 \
      --output experiments/architecture-comparison/mobile-memory/results/memory-raw.jsonl

The runner keeps completed process runs, verifies the saved emulator fingerprint and APK hashes, discards only incomplete runs, and resumes at the requested round. The tracked [raw Android memory samples](../experiments/architecture-comparison/mobile-memory/results/memory-raw.jsonl) and [derived summary](../experiments/architecture-comparison/mobile-memory/results/memory-summary.json) retain every measured stage and range. The app templates and runners are in [mobile-memory](../experiments/architecture-comparison/mobile-memory/).

## ✅ Reproduction and artifacts

The protocol, fixtures, and source prototypes are under [experiments/architecture-comparison/](../experiments/architecture-comparison/). Raw records and derived results:

- [Raw benchmark samples](../experiments/architecture-comparison/results/benchmark-raw.jsonl)
- [Benchmark summary and host metadata](../experiments/architecture-comparison/results/benchmark-summary.json)
- [Producer build timing samples](../experiments/architecture-comparison/results/build-raw.jsonl)
- [Package/install and consumer build measurements](../experiments/architecture-comparison/results/delivery-results.json)
- [Maintenance probe tests and timings](../experiments/architecture-comparison/results/maintenance-probes.json)

From the repository root, after installing the pinned prototype toolchains and dependencies:

    TMPDIR=/path/to/disk-backed-temp     ARCH_COMPARISON_TARGET_DIR=/path/to/persistent-cargo-targets     CARGO_BUILD_JOBS=2     python3 experiments/architecture-comparison/benchmarks/run_benchmarks.py

    python3 experiments/architecture-comparison/benchmarks/summarize_benchmarks.py

The first command rebuilds and re-runs the six workers, replacing the benchmark records. The original benchmark summary metadata records repository HEAD eae49d6 at launch; the worktree also contained the prototype and harness changes subsequently included with these artifacts. The final experiment commit contains the source, scripts, report, and results together. The recorded SHA is the launch HEAD, not a complete source identity on its own. The JSONL samples are retained for independent re-analysis.

The broader Architecture A platform claims and caveats are documented in [binding-packaging-poc.md](binding-packaging-poc.md). This evaluation does not begin production SDK development and does not change the approved architecture.
