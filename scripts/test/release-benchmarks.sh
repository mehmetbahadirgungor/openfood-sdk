#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
source scripts/package/native-platform.sh
openfood_native_platform
separator=:
if [[ $native_os == win ]]; then separator=';'; fi
swift_bench=${OPENFOOD_BENCH_SWIFT:-1}
if [[ $native_os == win ]]; then swift_bench=0; fi

export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$root/target}"
mkdir -p -- "$CARGO_TARGET_DIR"
target=$(cd -- "$CARGO_TARGET_DIR" && pwd)

# Resolve local toolchains cleanly (respect env overrides if caller sets them).
TSC=${TSC:-tsc}
WASM_BINDGEN=${WASM_BINDGEN:-$root/target/openfood-tools/wasm-bindgen-0.2.130/bin/wasm-bindgen}
if [[ -z ${PYTHON:-} && -x $root/target/openfood-tools/python-packaging/bin/python ]]; then
    PYTHON=$root/target/openfood-tools/python-packaging/bin/python
fi
PYTHON=${PYTHON:-python3}
SWIFT_BIN=${SWIFT_BIN:-$root/target/openfood-tools/swift-6.4.3/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin}
SWIFTC=${SWIFTC:-$SWIFT_BIN/swiftc}
JVM_DIR=$root/target/openfood-tools/jvm
KOTLINC=${KOTLINC:-$JVM_DIR/kotlinc/bin/kotlinc}
JNA_JAR=${JNA_JAR:-$JVM_DIR/jna-5.17.0.jar}
COROUTINES_JAR=${COROUTINES_JAR:-$JVM_DIR/kotlinc/lib/kotlinx-coroutines-core-jvm.jar}
SERIALIZATION_JSON_JAR=${SERIALIZATION_JSON_JAR:-$JVM_DIR/kotlinx-serialization-json-jvm-1.9.0.jar}
SERIALIZATION_CORE_JAR=${SERIALIZATION_CORE_JAR:-$JVM_DIR/kotlinx-serialization-core-jvm-1.9.0.jar}
SERIALIZATION_PLUGIN=${SERIALIZATION_PLUGIN:-$JVM_DIR/kotlinc/lib/kotlinx-serialization-compiler-plugin.jar}
KOTLIN_STDLIB=${KOTLIN_STDLIB:-$JVM_DIR/kotlinc/lib/kotlin-stdlib.jar}
export DOTNET_ROOT="${DOTNET_ROOT:-$root/target/openfood-tools/dotnet-10.0.404}"
DOTNET=${DOTNET:-$DOTNET_ROOT/dotnet}
if [[ ${OPENFOOD_M12_DOTNET:-} == 1 ]]; then
    source scripts/test/m12-dotnet.sh
    m12_verify_dotnet "$DOTNET"
fi

work=$(mktemp -d)
server_pid=''
cleanup() {
    if [[ -n $server_pid ]]; then
        kill "$server_pid" 2>/dev/null || true
        wait "$server_pid" 2>/dev/null || true
    fi
    rm -rf -- "$work"
}
trap cleanup EXIT

export DOTNET_CLI_HOME="$work/dotnet-home"
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_GENERATE_ASPNET_CERTIFICATE=false DOTNET_NOLOGO=1

echo "=== 1. Building release native and WASM artifacts ==="
# Reuse remapped release artifacts already built by M12 packaging without leaking
# CARGO_ENCODED_RUSTFLAGS into the separate TLS benchmark build below.
(
    source scripts/package/remap-rustflags.sh
    if [[ $native_os == osx ]]; then
        cargo build --locked --release \
            -p openfood-dart-bridge \
            -p openfood-javascript \
            -p openfood-uniffi \
            -p openfood-csharp \
            -p openfood-off-native \
            -p openfood-usda-native
        # PyO3 extension-module cdylibs on Darwin require dynamic_lookup when invoked via cargo directly.
        PYO3_PYTHON="$PYTHON" cargo rustc --locked --release -p openfood-python \
            -- -C link-arg=-undefined -C link-arg=dynamic_lookup
    else
        PYO3_PYTHON="$PYTHON" cargo build --locked --release \
            -p openfood-dart-bridge \
            -p openfood-python \
            -p openfood-javascript \
            -p openfood-uniffi \
            -p openfood-csharp \
            -p openfood-off-native \
            -p openfood-usda-native
    fi
    cargo build --locked --release --target wasm32-unknown-unknown \
        -p openfood-javascript \
        -p openfood-off-web \
        -p openfood-usda-web \
        -p openfood-dart-bridge
)
bindgen=${OPENFOOD_M12_BINDGEN:-$target/debug/openfood-bindgen$exe_suffix}
if [[ -z ${OPENFOOD_M12_BINDGEN:-} ]]; then
    cargo build --locked -p openfood-uniffi --features bindgen --bin openfood-bindgen
fi

echo
echo "=== 2. Binary and WASM size baselines ==="
printf '%-36s %12s %12s\n' "artifact" "raw_bytes" "gzip_bytes"
for path in \
    "$target/release/${lib_prefix}openfood_dart_bridge.$lib_suffix" \
    "$target/release/${lib_prefix}_native.$lib_suffix" \
    "$target/release/${lib_prefix}openfood_javascript.$lib_suffix" \
    "$target/release/${lib_prefix}openfood_uniffi.$lib_suffix" \
    "$target/release/${lib_prefix}openfood_csharp.$lib_suffix" \
    "$target/release/${lib_prefix}openfood_off_native.$lib_suffix" \
    "$target/release/${lib_prefix}openfood_usda_native.$lib_suffix" \
    "$target/wasm32-unknown-unknown/release/openfood_javascript.wasm" \
    "$target/wasm32-unknown-unknown/release/openfood_off_web.wasm" \
    "$target/wasm32-unknown-unknown/release/openfood_usda_web.wasm" \
    "$target/wasm32-unknown-unknown/release/openfood_dart_bridge.wasm"
do
    raw=$(wc -c < "$path")
    gz=$(gzip -9 -c "$path" | wc -c)
    printf '%-36s %12s %12s\n' "$(basename "$path")" "$raw" "$gz"
done

echo
echo "=== 3. Rust multi-thread core + controlled loopback HTTPS E2E ==="
mkdir -p "$work/tls"
"$PYTHON" "$root/tests/compatibility/server.py" "$work/tls" > "$work/server.log" 2>&1 &
server_pid=$!
for _ in {1..600}; do
    if [[ -s "$work/tls/port" && -s "$work/tls/cert.der" ]]; then break; fi
    if ! kill -0 "$server_pid" 2>/dev/null; then
        printf 'Benchmark HTTPS fixture server (pid=%s) exited before ready.\n' "$server_pid" >&2
        cat "$work/server.log" >&2
        exit 1
    fi
    sleep 0.1
done
if [[ ! -s "$work/tls/port" || ! -s "$work/tls/cert.der" ]]; then
    printf 'Timed out waiting for benchmark HTTPS fixture server (pid=%s).\n' "$server_pid" >&2
    cat "$work/server.log" >&2
    exit 1
fi
CARGO_TARGET_DIR="$target/bench-tls" \
OPENFOOD_BENCH_HTTPS_BASE="https://127.0.0.1:$(cat "$work/tls/port")" \
OPENFOOD_INTERNAL_TEST_CA_DER=$(openfood_native_path "$work/tls/cert.der") \
    bash "$root/scripts/test/release-core-benchmark.sh"

echo
echo "=== 4. Non-Rust FFI overhead & WASM micro-baselines (500 in-memory searches, p50/p95/p99 us) ==="
printf 'binding,samples,p50_us,p95_us,p99_us\n'

# 4a. Node.js (N-API)
platform=$(node -e 'process.stdout.write(`${process.platform}-${process.arch}`)')
mkdir -p "$work/node/node_modules/openfood/native/$platform"
cp "$root/packages/javascript/openfood/"{package.json,node.mjs,node.d.mts,README.md} "$work/node/node_modules/openfood/"
cp "$target/release/${lib_prefix}openfood_javascript.$lib_suffix" "$work/node/node_modules/openfood/native/$platform/openfood.node"
"$TSC" --project "$root/packages/javascript/openfood/tsconfig.json" --outDir "$work/node/node_modules/openfood/dist"
node --input-type=module - "$work/node/node_modules/openfood/node.mjs" <<'JS'
import { performance } from 'node:perf_hooks';
import { pathToFileURL } from 'node:url';
const { OpenFoodClient } = await import(pathToFileURL(process.argv[2]).href);
const pantry = {
  id: 'pantry',
  capabilities: { textSearch: true },
  search({ query }) {
    return {
      foods: [{ identity: { providerId: 'pantry', externalId: 'oats' }, name: `Rolled ${query}`, provenance: { retrievedAt: '2026-01-01T00:00:00Z' } }],
      totalCount: 1n,
    };
  },
};
const client = new OpenFoodClient({ providers: [pantry] });
for (let i = 0; i < 50; i++) await client.search('oats');
const times = [];
for (let i = 0; i < 500; i++) {
  const t0 = performance.now();
  const r = await client.search('oats');
  if (r.items.length !== 1) throw new Error('missing item');
  times.push((performance.now() - t0) * 1000.0);
}
await client.close();
times.sort((a, b) => a - b);
const p = (q) => times[Math.ceil(times.length * q / 100) - 1].toFixed(2);
console.log(`node_napi,${times.length},${p(50)},${p(95)},${p(99)}`);
JS

# 4b. Browser JS/WASM (V8 WebAssembly engine via initializeOpenFood)
mkdir -p "$work/wasm/openfood/wasm"
cp "$root/packages/javascript/openfood/"{package.json,browser.mjs,browser.d.mts} "$work/wasm/openfood/"
cp -a "$work/node/node_modules/openfood/dist" "$work/wasm/openfood/"
"$WASM_BINDGEN" --target web --no-typescript --out-dir "$work/wasm/openfood/wasm" \
    "$target/wasm32-unknown-unknown/release/openfood_javascript.wasm"
wasm_raw=$(wc -c < "$work/wasm/openfood/wasm/openfood_javascript_bg.wasm")
wasm_gz=$(gzip -9 -c "$work/wasm/openfood/wasm/openfood_javascript_bg.wasm" | wc -c)
node --input-type=module - "$work/wasm/openfood" "$wasm_raw" "$wasm_gz" <<'JS'
import fs from 'node:fs';
import { performance } from 'node:perf_hooks';
import { pathToFileURL } from 'node:url';
const pkgDir = process.argv[2];
const { initializeOpenFood, OpenFoodClient } = await import(pathToFileURL(`${pkgDir}/browser.mjs`).href);
const tInit = performance.now();
await initializeOpenFood(fs.readFileSync(`${pkgDir}/wasm/openfood_javascript_bg.wasm`));
const initMs = (performance.now() - tInit).toFixed(2);
const pantry = {
  id: 'pantry',
  capabilities: { textSearch: true },
  search({ query }) {
    return {
      foods: [{ identity: { providerId: 'pantry', externalId: 'oats' }, name: `Rolled ${query}`, provenance: { retrievedAt: '2026-01-01T00:00:00Z' } }],
      totalCount: 1n,
    };
  },
};
const client = new OpenFoodClient({ providers: [pantry] });
for (let i = 0; i < 20; i++) await client.search('oats');
const times = [];
for (let i = 0; i < 200; i++) {
  const t0 = performance.now();
  const r = await client.search('oats');
  if (r.items.length !== 1) throw new Error('missing item');
  times.push((performance.now() - t0) * 1000.0);
}
await client.close();
times.sort((a, b) => a - b);
const p = (q) => times[Math.ceil(times.length * q / 100) - 1].toFixed(2);
console.log(`js_wasm_v8,${times.length},${p(50)},${p(95)},${p(99)} (init_ms=${initMs}, wasm_bg_raw=${process.argv[3]}, wasm_bg_gz=${process.argv[4]})`);
JS

# 4c. Python (PyO3)
mkdir -p "$work/pypkg"
cp -a "$root/packages/python/openfood/openfood" "$work/pypkg/openfood"
ext_suffix=$("$PYTHON" -c "import sys, sysconfig; sys.stdout.write(sysconfig.get_config_var('EXT_SUFFIX'))")
cp "$target/release/${lib_prefix}_native.$lib_suffix" "$work/pypkg/openfood/_native${ext_suffix}"
PYTHONPATH=$(openfood_native_path "$work/pypkg") "$PYTHON" - <<'PY'
import asyncio, time
from openfood import Food, FoodIdentity, FoodProvider, OpenFoodClient, Provenance, ProviderCapabilities, ProviderSearchPage

class Pantry(FoodProvider):
    id = 'pantry'
    capabilities = ProviderCapabilities(text_search=True)
    async def search(self, req, opt):
        return ProviderSearchPage((Food(FoodIdentity('pantry', 'oats'), f'Rolled {req.query}', Provenance('2026-01-01T00:00:00Z')),), total_count=1)

async def main():
    async with OpenFoodClient(providers=[Pantry()]) as client:
        for _ in range(50):
            await client.search('oats')
        times = []
        for _ in range(500):
            t0 = time.perf_counter_ns()
            r = await client.search('oats')
            assert len(r.items) == 1
            times.append((time.perf_counter_ns() - t0) / 1000.0)
        times.sort()
        p = lambda q: f'{times[(len(times)*q + 99)//100 - 1]:.2f}'
        print(f'python_pyo3,{len(times)},{p(50)},{p(95)},{p(99)}')

asyncio.run(main())
PY

# 4d. Dart (FRB)
mkdir -- "$work/dart"
dart_package=$(openfood_native_path "$root/packages/dart/openfood")
cat > "$work/dart/pubspec.yaml" <<YAML
name: openfood_release_benchmark
publish_to: none
environment:
  sdk: '>=3.10.0 <4.0.0'
dependencies:
  openfood: {path: "$dart_package"}
YAML
cat > "$work/dart/bench.dart" <<'DART'
import 'dart:io';
import 'package:openfood/openfood.dart';

final class Pantry extends FoodProvider {
  @override
  String get id => 'pantry';
  @override
  ProviderCapabilities get capabilities => const ProviderCapabilities(textSearch: true);
  @override
  Future<ProviderSearchPage> search(ProviderSearchRequest req, ProviderRequestOptions ctx) async =>
      ProviderSearchPage(
        foods: [Food(identity: FoodIdentity(providerId: 'pantry', externalId: 'oats'), name: 'Rolled ${req.query}', provenance: Provenance(retrievedAt: DateTime.utc(2026)))],
        totalCount: BigInt.one,
      );
}

Future<void> main(List<String> args) async {
  final client = await OpenFoodClient.create(nativeLibraryPath: args.single, providers: [Pantry()]);
  try {
    for (var i = 0; i < 50; i++) {
      await client.search('oats');
    }
    final times = <int>[];
    final sw = Stopwatch()..start();
    for (var i = 0; i < 500; i++) {
      final t0 = sw.elapsedMicroseconds;
      final res = await client.search('oats');
      if (res.items.length != 1) throw StateError('missing');
      times.add(sw.elapsedMicroseconds - t0);
    }
    times.sort();
    String pct(int q) => times[(times.length * q + 99) ~/ 100 - 1].toDouble().toStringAsFixed(2);
    print('dart_frb,${times.length},${pct(50)},${pct(95)},${pct(99)}');
  } finally {
    await client.close();
  }
  exit(0);
}
DART
(
    cd "$work/dart"
    "${DART:-dart}" pub get >/dev/null
    "${DART:-dart}" run bench.dart "$target/release/${lib_prefix}openfood_dart_bridge.$lib_suffix"
)

# 4e. Swift (UniFFI)
if [[ $swift_bench == 1 ]]; then
mkdir -p "$work/swift"
"$bindgen" generate "$target/release/${lib_prefix}openfood_uniffi.$lib_suffix" \
    --language swift --out-dir "$work/swift" --no-format >/dev/null
if [[ $native_os == linux && $native_arch == x64 ]]; then
    export LD_LIBRARY_PATH="$root/target/openfood-tools/swift-6.4.3/compat/usr/lib/x86_64-linux-gnu:$root/target/openfood-tools/swift-6.4.3/swift-6.4.3-RELEASE-ubuntu24.04/usr/lib/swift/linux:${LD_LIBRARY_PATH:-}"
fi
modulemap="$work/swift/OpenFoodBridgeFFI.modulemap"
swift_bridge_linker_args=()
if [[ $native_os == osx ]]; then
    swift_bridge_linker_args=(-Xlinker -install_name -Xlinker @rpath/libOpenFoodBridge.dylib)
fi
"$SWIFTC" -swift-version 6 -parse-as-library -emit-library -emit-module \
    -module-name OpenFoodBridge -emit-module-path "$work/swift/OpenFoodBridge.swiftmodule" \
    -I "$work/swift" -Xcc "-fmodule-map-file=$modulemap" \
    -L "$target/release" -lopenfood_uniffi -Xlinker -rpath -Xlinker "$target/release" \
    ${swift_bridge_linker_args[@]+"${swift_bridge_linker_args[@]}"} \
    "$work/swift/OpenFoodBridge.swift" -o "$work/swift/libOpenFoodBridge.$lib_suffix"
"$SWIFTC" -swift-version 6 -parse-as-library -emit-module \
    -module-name OpenFood -emit-module-path "$work/swift/OpenFood.swiftmodule" \
    -I "$work/swift" -Xcc "-fmodule-map-file=$modulemap" \
    -emit-library -static "$root"/packages/swift/openfood/Sources/OpenFood/*.swift -o "$work/swift/libOpenFood.a"
cat > "$work/swift/bench.swift" <<'SWIFT'
import Foundation
import OpenFood

final class Pantry: FoodProvider {
    let id = "pantry"
    let capabilities = ProviderCapabilities(textSearch: true)
    func search(_ request: ProviderSearchRequest, context: ProviderContext) async throws -> ProviderSearchPage {
        ProviderSearchPage(
            foods: [Food(identity: FoodIdentity(providerId: "pantry", externalId: "oats"), name: "Rolled \(request.query)", provenance: Provenance(retrievedAt: "2026-01-01T00:00:00Z"))],
            totalCount: 1
        )
    }
}

@main
struct Bench {
    static func main() async throws {
        let client = try OpenFoodClient(providers: [Pantry()])
        for _ in 0..<50 { _ = try await client.search("oats") }
        var times: [Double] = []
        times.reserveCapacity(500)
        let clock = ContinuousClock()
        for _ in 0..<500 {
            let start = clock.now
            let page = try await client.search("oats")
            precondition(page.result.items.count == 1)
            let d = clock.now - start
            times.append(Double(d.components.seconds) * 1_000_000.0 + Double(d.components.attoseconds) / 1e12)
        }
        await client.close()
        times.sort()
        func p(_ q: Int) -> String { String(format: "%.2f", times[(times.count * q + 99) / 100 - 1]) }
        print("swift_uniffi,\(times.count),\(p(50)),\(p(95)),\(p(99))")
    }
}
SWIFT
"$SWIFTC" -O -swift-version 6 -parse-as-library \
    -I "$work/swift" -Xcc "-fmodule-map-file=$modulemap" \
    -L "$work/swift" -lOpenFood -lOpenFoodBridge -Xlinker -rpath -Xlinker "$work/swift" \
    "$work/swift/bench.swift" -o "$work/swift/bench"
"$work/swift/bench"
else
    printf 'Swift benchmark omitted from %s batch\n' "$native_rid" >&2
fi

# 4f. Kotlin/JVM (UniFFI JNA)
mkdir -p "$work/jvm"
"$bindgen" generate "$target/release/${lib_prefix}openfood_uniffi.$lib_suffix" \
    --language kotlin --out-dir "$work/jvm" --no-format >/dev/null
cat > "$work/jvm/Bench.kt" <<'KOTLIN'
import kotlinx.coroutines.runBlocking
import org.openfood.sdk.*

private class BenchPantry : FoodProvider {
    override val id = "pantry"
    override val capabilities = ProviderCapabilities(textSearch = true)
    override suspend fun search(request: ProviderSearchRequest, context: ProviderContext) = ProviderSearchPage(
        foods = listOf(Food(FoodIdentity("pantry", "oats"), "Rolled ${request.query}", Provenance("2026-01-01T00:00:00Z"))),
        totalCount = 1.toBigInteger(),
    )
}

fun main() = runBlocking {
    val client = OpenFoodClient(providers = listOf(BenchPantry()))
    try {
        repeat(50) { client.search("oats").close() }
        val times = DoubleArray(500)
        for (i in 0 until 500) {
            val t0 = System.nanoTime()
            val page = client.search("oats")
            check(page.result.items.size == 1)
            page.close()
            times[i] = (System.nanoTime() - t0) / 1000.0
        }
        times.sort()
        fun p(q: Int) = String.format(java.util.Locale.US, "%.2f", times[(times.size * q + 99) / 100 - 1])
        println("kotlin_jvm_jna,${times.size},${p(50)},${p(95)},${p(99)}")
    } finally {
        client.close()
    }
}
KOTLIN
deps=$(openfood_native_path "$JNA_JAR")$separator$(openfood_native_path "$COROUTINES_JAR")$separator$(openfood_native_path "$SERIALIZATION_JSON_JAR")$separator$(openfood_native_path "$SERIALIZATION_CORE_JAR")$separator$(openfood_native_path "$KOTLIN_STDLIB")
"$KOTLINC" "$work/jvm/org/openfood/sdk/internal/bridge/openfood_uniffi.kt" \
    "$root"/packages/jvm/openfood/src/main/kotlin/org/openfood/sdk/*.kt \
    "$work/jvm/Bench.kt" \
    -jvm-target 17 -classpath "$deps" -Xplugin="$(openfood_native_path "$SERIALIZATION_PLUGIN")" -include-runtime -d "$work/jvm/bench.jar"
"${JAVA:-java}" -Djna.library.path="$(openfood_native_path "$target/release")" \
    -cp "$(openfood_native_path "$work/jvm/bench.jar")$separator$deps" BenchKt

# 4g. C#/.NET (C ABI)
mkdir -p "$work/cs"
cat > "$work/cs/Bench.csproj" <<CSPROJ
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net10.0</TargetFramework>
    <ImplicitUsings>enable</ImplicitUsings>
    <Nullable>enable</Nullable>
    <AllowUnsafeBlocks>true</AllowUnsafeBlocks>
  </PropertyGroup>
  <ItemGroup>
    <ProjectReference Include="$(openfood_native_path "$root/packages/dotnet/OpenFood/OpenFood.csproj")" />
  </ItemGroup>
</Project>
CSPROJ
cat > "$work/cs/Program.cs" <<'CS'
using System.Diagnostics;
using System.Globalization;
using OpenFood;

await using var client = new OpenFoodClient(null, [new BenchPantry()]);
for (var i = 0; i < 50; i++)
{
    using var warm = await client.SearchAsync("oats");
}
var times = new double[500];
for (var i = 0; i < 500; i++)
{
    var t0 = Stopwatch.GetTimestamp();
    using var page = await client.SearchAsync("oats");
    if (page.Result.Items.Count != 1) throw new InvalidOperationException("missing");
    times[i] = Stopwatch.GetElapsedTime(t0).TotalMicroseconds;
}
Array.Sort(times);
string P(int q) => times[(times.Length * q + 99) / 100 - 1].ToString("F2", CultureInfo.InvariantCulture);
Console.WriteLine($"csharp_c_abi,{times.Length},{P(50)},{P(95)},{P(99)}");

sealed class BenchPantry : IFoodProvider
{
    public string Id => "pantry";
    public ProviderCapabilities Capabilities => new() { TextSearch = true };
    public Task<ProviderSearchPage> SearchAsync(ProviderSearchRequest req, ProviderContext ctx) =>
        Task.FromResult(new ProviderSearchPage(
            [new Food(new FoodIdentity("pantry", "oats"), $"Rolled {req.Query}", new Provenance("2026-01-01T00:00:00Z"))],
            TotalCount: 1));
}
CS
"$DOTNET" build "$work/cs/Bench.csproj" --configuration Release \
    --artifacts-path "$work/cs/artifacts" --output "$work/cs/out" >/dev/null
cp -- "$target/release/${lib_prefix}openfood_csharp.$lib_suffix" "$work/cs/out/"
"$DOTNET" "$work/cs/out/Bench.dll"
