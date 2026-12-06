#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD

if [[ $(uname -s) != Linux || $(uname -m) != x86_64 ]]; then
    printf '%s\n' 'Compatibility runner currently targets Linux x86_64.' >&2
    exit 1
fi

targets=("$@")
if [[ ${#targets[@]} == 0 ]]; then
    targets=(rust dart python javascript swift jvm dotnet)
fi

resolve_tool() {
    case "$1" in
        /*) printf '%s\n' "$1" ;;
        */*) printf '%s\n' "$root/$1" ;;
        *) printf '%s\n' "$1" ;;
    esac
}

compat_target="$root/target/compatibility"
compat_rustflags="${RUSTFLAGS:+$RUSTFLAGS }--cfg openfood_internal_test_tls_roots"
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

mkdir -p "$work/tls"
python3 "$root/tests/compatibility/server.py" "$work/tls" > "$work/server.log" 2>&1 &
server_pid=$!
for _ in {1..100}; do
    if [[ -s "$work/tls/port" && -s "$work/tls/cert.der" ]]; then break; fi
    if ! kill -0 "$server_pid" 2>/dev/null; then
        cat "$work/server.log" >&2
        exit 1
    fi
    sleep 0.05
done
if [[ ! -s "$work/tls/port" ]]; then
    cat "$work/server.log" >&2
    exit 1
fi

export OPENFOOD_COMPAT_BASE_URL="https://127.0.0.1:$(cat "$work/tls/port")"
export OPENFOOD_INTERNAL_TEST_CA_DER="$work/tls/cert.der"
export OPENFOOD_COMPAT_EXPECTED="$root/tests/compatibility/expected.json"

CARGO_TARGET_DIR="$compat_target" RUSTFLAGS="$compat_rustflags" \
    cargo build --locked -p openfood-dart-bridge -p openfood-uniffi -p openfood-javascript \
    -p openfood-csharp -p openfood-off-native -p openfood-usda-native
CARGO_TARGET_DIR="$compat_target" \
    cargo build --locked -p openfood-uniffi --features bindgen --bin openfood-bindgen

debug_dir="$compat_target/debug"

run_rust() {
    CARGO_TARGET_DIR="$compat_target" RUSTFLAGS="$compat_rustflags" \
        cargo test --locked -p openfood-provider-live-checks --test compatibility -- --ignored --nocapture
}

run_dart() {
    (
        cd "$root/packages/dart/openfood"
        dart pub get --offline >/dev/null
    )
    consumer="$work/dart"
    mkdir -p "$consumer"
    ln -s "$root/tests" "$consumer/tests"
    cp "$root/tests/compatibility/dart/run.dart" "$consumer/run.dart"
    cat > "$consumer/pubspec.yaml" <<YAML
name: openfood_compatibility
publish_to: none
environment:
  sdk: '>=3.10.0 <4.0.0'
dependencies:
  openfood:
    path: $root/packages/dart/openfood
  openfood_off:
    path: $root/packages/dart/openfood_off
  openfood_usda:
    path: $root/packages/dart/openfood_usda
dependency_overrides:
  openfood:
    path: $root/packages/dart/openfood
YAML
    (
        cd "$consumer"
        dart pub get --offline >/dev/null
        OPENFOOD_DART_LIBRARY="$debug_dir/libopenfood_dart_bridge.so" \
        OPENFOOD_OFF_LIBRARY="$debug_dir/libopenfood_off_native.so" \
        OPENFOOD_USDA_LIBRARY="$debug_dir/libopenfood_usda_native.so" \
            dart run run.dart
    )
}

run_python() {
    local python maturin py_work
    python=$(resolve_tool "${PYTHON:-python3}")
    maturin=$(resolve_tool "${MATURIN:-maturin}")
    py_work="$work/python"
    mkdir -p "$py_work/wheels" "$py_work/packages"
    (
        cd "$root/packages/python/openfood"
        CARGO_TARGET_DIR="$compat_target" RUSTFLAGS="$compat_rustflags" \
            "$maturin" build --locked --interpreter "$python" --out "$py_work/wheels" >/dev/null
    )
    "$python" -m zipfile -e "$py_work/wheels/"openfood-*.whl "$py_work/packages"
    for p in off usda; do
        cp -R "$root/packages/python/openfood-$p/openfood_$p" "$py_work/packages/"
        mkdir -p "$py_work/packages/openfood_$p/_native"
        cp "$debug_dir/libopenfood_${p}_native.so" "$py_work/packages/openfood_$p/_native/"
    done
    PYTHONPATH="$py_work/packages" "$python" "$root/tests/compatibility/python/run.py"
}

run_javascript() {
    local tsc js_work
    tsc=$(command -v -- "${TSC:-tsc}")
    js_work="$work/javascript"
    mkdir -p "$js_work/node_modules"
    ln -s "$root/tests" "$js_work/tests"
    for name in openfood openfood-off openfood-usda; do
        local pkg="$js_work/node_modules/$name"
        mkdir -p "$pkg/native/linux-x64"
        cp "$root/packages/javascript/$name/"{package.json,node.mjs,node.d.mts} "$pkg/"
        if [[ $name == openfood ]]; then
            cp "$debug_dir/libopenfood_javascript.so" "$pkg/native/linux-x64/openfood.node"
            "$tsc" --project "$root/packages/javascript/openfood/tsconfig.json" --outDir "$pkg/dist"
        else
            local prov=${name#openfood-}
            cp "$debug_dir/libopenfood_${prov}_native.so" "$pkg/native/linux-x64/"
        fi
    done
    cp "$root/tests/compatibility/javascript/run.mjs" "$js_work/run.mjs"
    (
        cd "$js_work"
        node run.mjs
    )
}

run_swift() {
    local swiftc swift_work generated
    swiftc=${SWIFTC:-swiftc}
    swift_work="$work/swift"
    generated="$swift_work/generated"
    mkdir -p "$generated"
    "$debug_dir/openfood-bindgen" generate "$debug_dir/libopenfood_uniffi.so" \
        --language swift --out-dir "$generated" --no-format
    local modulemap="$generated/OpenFoodBridgeFFI.modulemap"
    "$swiftc" -swift-version 6 -parse-as-library -emit-library -emit-module \
        -module-name OpenFoodBridge -emit-module-path "$generated/OpenFoodBridge.swiftmodule" \
        -I "$generated" -Xcc "-fmodule-map-file=$modulemap" \
        -L "$debug_dir" -lopenfood_uniffi -Xlinker -rpath -Xlinker "$debug_dir" \
        "$generated/OpenFoodBridge.swift" -o "$generated/libOpenFoodBridge.so"
    "$swiftc" -swift-version 6 -warnings-as-errors -parse-as-library \
        -emit-module -module-name OpenFood -emit-module-path "$generated/OpenFood.swiftmodule" \
        -I "$generated" -Xcc "-fmodule-map-file=$modulemap" \
        -emit-library -static "$root/packages/swift/openfood/Sources/OpenFood/"*.swift \
        -o "$generated/libOpenFood.a"

    for prov in Off Usda; do
        local lower=${prov,,}
        local mod="OpenFood${prov}Native"
        local dir="$generated/$mod"
        mkdir -p "$dir"
        printf '%s\n' "const char *openfood_${lower}_native_path_v1(void);" > "$dir/$mod.h"
        printf 'module %s {\n    header "%s.h"\n    export *\n}\n' "$mod" "$mod" > "$dir/module.modulemap"
        "$swiftc" -swift-version 6 -warnings-as-errors -parse-as-library \
            -emit-module -module-name "OpenFood$prov" -emit-module-path "$generated/OpenFood$prov.swiftmodule" \
            -I "$generated" -I "$dir" -Xcc "-fmodule-map-file=$modulemap" -Xcc "-fmodule-map-file=$dir/module.modulemap" \
            -emit-library -static "$root/packages/swift/openfood-$lower/Sources/OpenFood$prov/"*.swift \
            -o "$generated/libOpenFood$prov.a"
    done

    "$swiftc" -swift-version 6 -warnings-as-errors -parse-as-library \
        -I "$generated" \
        -I "$generated/OpenFoodOffNative" -Xcc "-fmodule-map-file=$generated/OpenFoodOffNative/module.modulemap" \
        -I "$generated/OpenFoodUsdaNative" -Xcc "-fmodule-map-file=$generated/OpenFoodUsdaNative/module.modulemap" \
        -Xcc "-fmodule-map-file=$modulemap" \
        -L "$generated" -L "$debug_dir" \
        -lOpenFoodOff -lOpenFoodUsda -lOpenFood -lOpenFoodBridge \
        -lopenfood_off_native -lopenfood_usda_native -lopenfood_uniffi \
        -Xlinker -rpath -Xlinker "$generated" -Xlinker -rpath -Xlinker "$debug_dir" \
        "$root/tests/compatibility/swift/run.swift" -o "$swift_work/compat-swift"
    "$swift_work/compat-swift"
}

run_jvm() {
    : "${JNA_JAR:?Set JNA_JAR}"
    : "${COROUTINES_JAR:?Set COROUTINES_JAR}"
    : "${SERIALIZATION_JSON_JAR:?Set SERIALIZATION_JSON_JAR}"
    : "${SERIALIZATION_CORE_JAR:?Set SERIALIZATION_CORE_JAR}"
    : "${SERIALIZATION_PLUGIN:?Set SERIALIZATION_PLUGIN}"
    local java=${JAVA:-java} kotlinc=${KOTLINC:-kotlinc} jvm_work
    jvm_work="$work/jvm"
    mkdir -p "$jvm_work/gen" "$jvm_work/res/linux-x86-64" "$jvm_work/classes"
    "$debug_dir/openfood-bindgen" generate "$debug_dir/libopenfood_uniffi.so" \
        --language kotlin --out-dir "$jvm_work/gen" --no-format
    cp "$debug_dir/libopenfood_off_native.so" "$debug_dir/libopenfood_usda_native.so" "$jvm_work/res/linux-x86-64/"
    local deps="$JNA_JAR:$COROUTINES_JAR:$SERIALIZATION_JSON_JAR:$SERIALIZATION_CORE_JAR"
    "$kotlinc" \
        "$jvm_work/gen/org/openfood/sdk/internal/bridge/openfood_uniffi.kt" \
        "$root/packages/jvm/openfood/src/main/kotlin/org/openfood/sdk/"*.kt \
        "$root/packages/jvm/openfood-off/src/main/kotlin/org/openfood/sdk/off/"*.kt \
        "$root/packages/jvm/openfood-usda/src/main/kotlin/org/openfood/sdk/usda/"*.kt \
        "$root/tests/compatibility/jvm/CompatibilityRunner.kt" \
        -jvm-target 17 -Werror -classpath "$deps" -Xplugin="$SERIALIZATION_PLUGIN" \
        -include-runtime -d "$jvm_work/compat.jar"
    "$java" -Djna.library.path="$debug_dir" \
        -cp "$jvm_work/compat.jar:$jvm_work/res:$deps" CompatibilityRunnerKt
}

run_dotnet() {
    local dotnet=${DOTNET:-dotnet} dn_work
    dn_work="$work/dotnet"
    mkdir -p "$dn_work/bin" "$dn_work/artifacts" "$dn_work/dotnet-home" "$dn_work/nuget"
    export DOTNET_CLI_HOME="$dn_work/dotnet-home" NUGET_PACKAGES="$dn_work/nuget"
    export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_GENERATE_ASPNET_CERTIFICATE=false DOTNET_NOLOGO=1
    "$dotnet" build "$root/tests/compatibility/dotnet/Compatibility.csproj" --configuration Release \
        --artifacts-path "$dn_work/artifacts" --output "$dn_work/bin" --verbosity quiet
    mkdir -p "$dn_work/bin/runtimes/linux-x64/native"
    cp "$debug_dir/libopenfood_csharp.so" "$debug_dir/libopenfood_off_native.so" "$debug_dir/libopenfood_usda_native.so" "$dn_work/bin/"
    cp "$debug_dir/libopenfood_csharp.so" "$debug_dir/libopenfood_off_native.so" "$debug_dir/libopenfood_usda_native.so" "$dn_work/bin/runtimes/linux-x64/native/"
    "$dotnet" "$dn_work/bin/Compatibility.dll"
}

for target in "${targets[@]}"; do
    "run_${target}"
done
