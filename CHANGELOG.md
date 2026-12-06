# OpenFood SDK changelog

## v0.1.0 development

Private MVP candidate. Release readiness is tracked in [IMPLEMENTATION_STATUS.md](IMPLEMENTATION_STATUS.md).

- Set up local Rust verification and manual CI (`5174d5f`)
- Implement the shared food, nutrition and request models (`4985537`)
- Define async provider and HTTPS transport contracts (`22ced61`)
- Implement core routing, lifecycle, and secure HTTPS transports (`904e1e8`)
- Add provider cache, resilience and localization policies (`d798615`)
- Exercise the browser Fetch transport in Chromium (`a97e817`)
- Implement the Open Food Facts and USDA provider adapters (`2ce057a`)
- Expose the public Rust SDK and verify its crate archives (`2c916a3`)
- Build the native Dart SDK and custom-provider bridge (`f322498`)
- Run the production Dart bridge in Chromium (`51eed70`)
- Add async custom ranking to the Dart SDK (`46f8b69`)
- Add the standalone Flutter pantry example (`b42ccae`)
- Load independent native OFF and USDA provider libraries (`bbae83d`)
- Install independent Dart provider archives on Linux (`962da8a`)
- Install independent Dart provider modules in browsers (`963f5a1`)
- Verify prebuilt Dart archives in standalone Flutter (`73c2f8e`)
- Build the PyO3 core and asyncio provider bridge (`f4b921c`)
- Install independent OFF and USDA Python wheels (`ae57d4c`)
- Complete Python policies, ranking and diagnostics (`1affbda`)
- Add shared TypeScript food and result models (`3f40c94`)
- Bind the shared OpenFood client to Node.js (`8e1195e`)
- Package the typed Node.js core with provider and ranking callbacks (`896f9e8`)
- Retain admitted JavaScript callbacks across provider removal (`79cbba5`)
- Verify independent OFF and USDA npm installs (`b04f4d0`)
- Share Python and JavaScript client policies (`56adfa2`)
- Validate direct browser JavaScript and independent WebAssembly providers (`587e73d`)
- Bind the shared OpenFood client through UniFFI (`d0529a8`)
- Expose typed Swift food, nutrition, and query values (`7eba144`)
- Connect the typed Swift client and provider callbacks (`2248d0b`)
- Package the SwiftPM core and independent native providers (`34a2d95`)
- Verify the shared UniFFI bridge from Kotlin and Java (`ffdb51a`)
- Expose the typed Kotlin and Java food model (`1a4ea3e`)
- Connect Kotlin coroutines and Java futures to the shared SDK (`89d2066`)
- Package the JVM core and independent Maven providers (`e048edb`)
- Bundle the Kotlin and Java SDK and providers for Android (`9a635b5`)
- Bind the shared Rust SDK through the C# C ABI (`991ec13`)
- Expose the typed C# food, nutrition, and request model (`d3b32aa`)
- Connect C# tasks, provider callbacks, and SDK policies (`4461250`)
- Package and verify the independent OpenFood NuGet providers (`ad9260c`)

### Audit remediation (pre-release hardening)

- Implement configurable fallback routing (`FR-028`) in Rust core and all six host SDKs
- Harden circuit breaker half-open recovery, custom-provider quota accounting, localization selection, cache byte bounds, and OFF/USDA normalization and header-based credential isolation
- Enforce bounded wire framing and `catch_unwind` ABI guards across native and browser callback bridges
- Align cross-SDK model validation, public JSON codecs, typed `NutritionSet` accessors, lifecycle cleanup, and error diagnostics across Dart, Python, JS/TS, Swift, Kotlin/Java, and C#
- Add multi-platform packaging scripts, `deny.toml` / `.cargo/audit.toml`, `THIRD_PARTY_NOTICES.txt` bundling across all seven ecosystems, ODbL/CC0 notices, and manual-dispatch CI workflows
- Add shared offline ephemeral-TLS cross-language compatibility suite, expand parser/wire fuzzing, verify coverage across all workspace and language SDKs, fix multi-thread benchmark concurrency, and add standalone Swift, JVM, and C# pantry examples
