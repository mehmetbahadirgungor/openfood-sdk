# Architecture A prototypes

These experimental bindings reuse the Rust core in `rust-core/` and expose it
through the existing candidate binding tools: NAPI-RS for JavaScript, PyO3 for
Python, and Flutter Rust Bridge (FRB) for Dart. They are comparison fixtures,
not production SDKs.

## Dart / Flutter

`dart/api.rs` is copied into a disposable FRB application by the contract
runner. FRB bindings are generated for that run; generated boilerplate and
platform packaging are not checked into this directory. The consumer contract
runs on the Dart VM against the generated Linux shared library.

```bash
python3 experiments/architecture-comparison/scripts/run-a-dart-contract.py
```

The API returns normalized search results as JSON, accepts custom providers as
asynchronous Dart callbacks, and exposes a cooperative cancellation token to
those callbacks. `contract.dart` exercises the same fixtures and mock server as
Architecture B, including cache behavior, registration/removal, cancellation,
timeouts, partial provider failure, and concurrent requests.

This validates the FRB/Dart call path on Linux. It does not measure Flutter app
packaging, Android/iOS/Web distribution, or a prebuilt consumer package; consult
`docs/binding-packaging-poc.md` for the broader platform evidence and gaps.

## Other bindings

- `javascript/`: NAPI-RS addon plus JS async-provider adapter. Run
  `bash experiments/architecture-comparison/architecture-a/javascript/build.sh`
  to build and run its contract.
- `python/`: PyO3 extension package. Run
  `python3 experiments/architecture-comparison/scripts/run-a-python-contract.py`
  to build an isolated wheel and execute its contract.
- `rust-core/`: shared async HTTP, parsing, normalization, aggregation,
  registration, cancellation, timeout, and cache implementation.
