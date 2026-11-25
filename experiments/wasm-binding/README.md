# Browser WebAssembly experiments

✅ Chromium and Firefox executed a prebuilt Flutter/FRB release Web bundle and a separate direct wasm-bindgen TypeScript consumer. The [acceptance matrix](../../docs/binding-packaging-poc.md) records POC-008 gaps and tested versions.

Install Chromium and Playwright Core 1.56.1. Put Playwright Core on `NODE_PATH`, put `wasm-pack` 0.13.1 on PATH, and set `CHROMIUM` if the executable is outside `/usr/bin/chromium`.

```bash
rustup target add wasm32-unknown-unknown
rustup component add rust-src --toolchain nightly
flutter precache --web
bash experiments/dart-binding/run-packages.sh "$APP"
bash experiments/wasm-binding/run.sh "$APP"
node experiments/wasm-binding/chromium-test.cjs "$APP/build/web"
TSC=/absolute/path/to/tsc bash experiments/wasm-binding/wasm-bindgen/run.sh
```

Prepare the disposable Flutter project using the [Dart experiment instructions](../dart-binding/README.md). The FRB CLI uses a nightly Rust toolchain with the WASM target. The browser runner serves the bundle with cross-origin isolation headers and verifies the Rust WASM response and runtime result. The direct TypeScript harness exercises cooperative abort and timeout, typed JS rejection, and same-origin Fetch through a registered provider.

The direct browser harness installs the core, OFF, and USDA npm tarballs
offline. Chromium executes the installed packages under a restrictive CSP
and checks both an allowed and a denied cross-origin request.

The Flutter release fixture downloads the core and separate provider archives
from a local hosted Pub registry and stages the core's prebuilt WebAssembly
and static bootstrap. The fixture serves from the origin root by default. Its test
headers use COOP/COEP, allow WebAssembly evaluation, and permit blob and data
workers. JavaScript evaluation remains disabled.

Set `POC_BROWSER=firefox` to run the same fixtures with the Playwright Firefox
installation. Both engines verify that at least two FRB workers initialize the Rust WASM module. The explicit garbage-collection checks run in Chromium.

For a subpath deployment, set `POC_BASE_HREF=/openfood/` for the build
and browser command. Set `POC_CROSS_ORIGIN_ASSETS=1` on the browser
command to serve the FRB Rust assets from a separate CORS/CORP origin.
The Flutter consumer installs its Pub packages and builds with Rust tools
excluded from PATH.
