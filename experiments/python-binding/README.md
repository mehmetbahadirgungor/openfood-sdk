# Python binding baseline

Status: **C ABI baseline PASS on Linux x64; PyO3 unverified**, 2026-11-24.

`ctypes-smoke.py` loads the two independently compiled Rust provider `.so` files from the Dart experiment. It checks ABI versioning, UTF-8, empty input, invalid oversized input, concurrent `asyncio` wrapper calls and a Python coroutine custom provider. It does **not** call Rust from PyO3, await a Rust future, or pass a Python callback into Rust. No wheel was created.

Run after `experiments/dart-binding/run-native-packages.sh` has built the provider libraries:

```bash
bash experiments/python-binding/run.sh \
  /path/to/openfood_binding_poc/poc_packages/poc_native_off/native/libpoc_native_off.so \
  /path/to/openfood_binding_poc/poc_packages/poc_native_usda/native/libpoc_native_usda.so
```

Recorded environment: Python 3.14.10 on Linux x64. PyO3, Maturin and `pyo3-async-runtimes` were not installed or cached; dependency download was blocked by DNS/network restrictions. The approved PyO3 candidate and package build therefore remain unverified.

## Reproducible PyO3 follow-up

In a network-enabled disposable checkout, pin PyO3 and its async integration, then build a wheel with Maturin. The acceptance test should:

1. `await` a Rust SDK operation from Python `asyncio`.
2. Have Rust invoke and await a Python async provider callback.
3. Run simultaneous OFF, USDA and custom-provider requests.
4. Map callback exceptions to a stable Python exception and error code.
5. Check cancellation, loop shutdown, callback lifetime, provider removal during an in-flight request and separate SDK instances.
6. Build a wheel, install it in a clean virtual environment with Rust removed from `PATH`, and import/run the tests on each supported Python ABI and OS.

Do not treat the ctypes baseline as evidence that PyO3 or wheel packaging passed. See the [binding POC report](../../docs/binding-packaging-poc.md#python--pyo3).

## PyO3 follow-up

The [acceptance report](../../docs/binding-packaging-poc.md) records runtime evidence and prerequisites.

```bash
TOKIO_WORKER_THREADS=2 bash experiments/python-binding/pyo3/run-linux.sh
```
