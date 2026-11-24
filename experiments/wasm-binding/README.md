# Browser WebAssembly validation procedure

Status: **BLOCKED and unverified**, 2026-11-24. No browser test has passed.

## Environment blocker observed

- Only `x86_64-unknown-linux-gnu` was installed in Rustup; `wasm32-unknown-unknown` could not be fetched because `static.rust-lang.org` DNS failed.
- FRB 2.13.0 `build-web` found no `wasm-pack`; its automatic `cargo install wasm-pack` failed because `index.crates.io` DNS failed.
- `flutter build web` attempted to download Flutter Web SDK for engine `ce82991aa89ac0542146e634aa48533cd8a89f67`; `storage.googleapis.com` DNS failed.
- Chromium was available, but there was no browser-ready WASM bundle to execute.
- `web-runtime.dart` passed `flutter analyze --no-pub` against the generated Dart/Rust bindings. This is a Dart static-analysis check only; it does not validate the WASM compiler or browser runtime.

## Validation on a network-enabled Linux host

Use the same Flutter framework and engine revision as the native experiment, install the matching Web SDK and Rust target, then run:

```bash
rustup target add wasm32-unknown-unknown
cargo install wasm-pack --locked
bash experiments/dart-binding/run-packages.sh /path/to/openfood_binding_poc
bash experiments/wasm-binding/run.sh /path/to/openfood_binding_poc
python3 -m http.server 8000 --directory /path/to/openfood_binding_poc/build/web
```

The build script copies the browser-only acceptance entrypoint into the disposable app, runs FRB `build-web`, then builds Flutter's production Web output. Serve the printed `build/web` directory. Open `http://localhost:8000` in Chromium and Firefox and require the UI/console to report `PASS POC-001/002/003/004A/005/006`. Inspect console and network logs for WASM fetch, initialization, MIME, CSP and CORS problems. Repeat from a production-mode static host, since development server success alone is insufficient. Record browser/OS versions and the generated WASM artifact hash.

Also run `cargo check --target wasm32-unknown-unknown` for the core and every dependency path. Resolve native-only crates, sockets, filesystem access, dynamic-library loading, blocking runtime assumptions and unsupported thread usage before claiming browser compatibility. Do not mark POC-008 PASS until the real browser runs all required operations against the production bundle.
