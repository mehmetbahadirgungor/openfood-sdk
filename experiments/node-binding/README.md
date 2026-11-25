# Node.js binding and package baseline

Status: **Node-API v8 C++ baseline PASS on Linux x64; NAPI-RS and TypeScript unverified**, 2026-11-24.

The harness compiles a small C++ Node-API addon against system headers. It loads independently compiled OFF and USDA C ABI libraries, packs core/OFF/USDA into three local npm tarballs, installs those tarballs offline in a clean consumer directory, and runs the consumer with Cargo and Rust removed from runtime `PATH`. Checks cover Promise behavior, UTF-8, empty input, error mapping and a custom JavaScript async callback returned through the addon's Promise-facing API.

The custom JavaScript callback stays in JavaScript; Rust does not invoke it. This baseline therefore does not validate NAPI-RS `ThreadsafeFunction`, Rust async callback dispatch or TypeScript declarations. The `.node` addon and provider `.so` files are Linux-only; there was no `tsc` binary to compile `index.d.ts`.

Run after `experiments/dart-binding/run-native-packages.sh` has built the Rust providers. Requirements: Node.js, npm, `clang++` and Node-API headers at `/usr/include/node/node_api.h`.

```bash
bash experiments/node-binding/run.sh \
  /path/to/openfood_binding_poc/poc_packages/poc_native_off/native/libpoc_native_off.so \
  /path/to/openfood_binding_poc/poc_packages/poc_native_usda/native/libpoc_native_usda.so
```

Recorded runtime: Node.js 22.23.1 and npm 10.9.8 on Linux x64.

## Reproducible NAPI-RS / TypeScript follow-up

In a network-enabled disposable crate, pin a current NAPI-RS release and generate an addon for the provider registry. Build with NAPI-RS tooling; run `tsc --noEmit` against package declarations. Verify an async Rust operation maps to a JavaScript Promise; Rust invokes async JS providers through the supported thread-safe function/event-loop mechanism; callback errors reject predictably; independent npm provider packages register to separate SDK instances; removal, in-flight requests, cancellation, worker threads and process shutdown release callbacks safely. Pack and install each npm tarball offline for Linux, macOS and Windows, with platform-specific native assets. Test browser packages separately with POC-008; Node addons do not run in a browser.

The Rust NAPI-RS crate was not cached and crates.io DNS was unavailable, so NAPI-RS and TypeScript execution remain unverified. See the [binding POC report](../../docs/binding-packaging-poc.md#javascript--typescript--napi-rs).

## NAPI-RS follow-up

The [acceptance report](../../docs/binding-packaging-poc.md) records runtime evidence and prerequisites.

```bash
TSC=/absolute/path/to/tsc bash experiments/node-binding/napi-rs/run-linux.sh
```
