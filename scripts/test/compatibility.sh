#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
source scripts/package/native-platform.sh
openfood_native_platform

targets=("$@")
if [[ ${#targets[@]} == 0 ]]; then
    targets=(rust dart python javascript swift jvm dotnet)
    if [[ $native_os == win ]]; then targets=(rust dart python javascript jvm dotnet); fi
fi
crates=()
for selection in "${targets[@]}"; do
    case "$selection" in
        rust|python) ;;
        dart) crates+=(-p openfood-dart-bridge) ;;
        javascript) crates+=(-p openfood-javascript) ;;
        swift)
            if [[ $native_os == win ]]; then printf '%s\n' 'Swift fixture requires Linux or Apple.' >&2; exit 2; fi
            crates+=(-p openfood-uniffi) ;;
        jvm) crates+=(-p openfood-uniffi) ;;
        dotnet) crates+=(-p openfood-csharp) ;;
        *) printf 'Unknown compatibility target: %s\n' "$selection" >&2; exit 2 ;;
    esac
done

resolve_tool() {
    case "$1" in
        /*|[A-Za-z]:/*|[A-Za-z]:\\*) printf '%s\n' "$1" ;;
        */*) printf '%s\n' "$root/$1" ;;
        *) printf '%s\n' "$1" ;;
    esac
}

compat_target=$(resolve_tool "${OPENFOOD_COMPAT_TARGET_DIR:-$root/target/compatibility}")
compat_target=${compat_target%/}
if [[ -n ${CARGO_TARGET_DIR:-} ]]; then
    caller_target=$(resolve_tool "$CARGO_TARGET_DIR")
    caller_target=${caller_target%/}
    if [[ $compat_target == "$caller_target" ]]; then
        printf '%s\n' 'Compatibility target directory must remain isolated from CARGO_TARGET_DIR.' >&2
        exit 2
    fi
fi
unset CARGO_ENCODED_RUSTFLAGS
compat_rustflags="${RUSTFLAGS:+$RUSTFLAGS }--cfg openfood_internal_test_tls_roots"
default_profile=debug
if [[ $native_os == osx ]]; then default_profile=release; fi
compat_profile=${OPENFOOD_COMPAT_PROFILE:-$default_profile}
cargo_profile_args=()
case "$compat_profile" in
    debug) ;;
    release) cargo_profile_args=(--release) ;;
    *) printf 'Unknown compatibility profile: %s\n' "$compat_profile" >&2; exit 2 ;;
esac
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
host_python=$(resolve_tool "${HOST_PYTHON:-python3}")
"$host_python" "$root/tests/compatibility/server.py" "$work/tls" > "$work/server.log" 2>&1 &
server_pid=$!
for _ in {1..600}; do
    if [[ -s "$work/tls/port" && -s "$work/tls/cert.der" ]]; then break; fi
    if ! kill -0 "$server_pid" 2>/dev/null; then
        printf 'Compatibility HTTPS fixture server (pid=%s) exited before ready.\n' "$server_pid" >&2
        cat "$work/server.log" >&2
        exit 1
    fi
    sleep 0.1
done
if [[ ! -s "$work/tls/port" || ! -s "$work/tls/cert.der" ]]; then
    printf 'Timed out waiting for compatibility HTTPS fixture server (pid=%s).\n' "$server_pid" >&2
    cat "$work/server.log" >&2
    exit 1
fi

export OPENFOOD_COMPAT_BASE_URL="https://127.0.0.1:$(cat "$work/tls/port")"
OPENFOOD_INTERNAL_TEST_CA_DER=$(openfood_native_path "$work/tls/cert.der")
OPENFOOD_COMPAT_EXPECTED=$(openfood_native_path "$root/tests/compatibility/expected.json")
export OPENFOOD_INTERNAL_TEST_CA_DER OPENFOOD_COMPAT_EXPECTED

if [[ " ${targets[*]} " != ' rust ' ]]; then
    CARGO_TARGET_DIR="$compat_target" RUSTFLAGS="$compat_rustflags" \
        cargo build --locked ${cargo_profile_args[@]+"${cargo_profile_args[@]}"} ${crates[@]+"${crates[@]}"} -p openfood-off-native -p openfood-usda-native
fi
bindgen=${OPENFOOD_M12_BINDGEN:-$compat_target/debug/openfood-bindgen$exe_suffix}
if [[ -z ${OPENFOOD_M12_BINDGEN:-} && ( " ${targets[*]} " == *' swift '* || " ${targets[*]} " == *' jvm '* ) ]]; then
    CARGO_TARGET_DIR="$compat_target" \
        cargo build --locked -p openfood-uniffi --features bindgen --bin openfood-bindgen
fi

lib_dir="$compat_target/$compat_profile"
off_lib="$lib_dir/${lib_prefix}openfood_off_native.$lib_suffix"
usda_lib="$lib_dir/${lib_prefix}openfood_usda_native.$lib_suffix"
uniffi_lib="$lib_dir/${lib_prefix}openfood_uniffi.$lib_suffix"

run_rust() {
    CARGO_TARGET_DIR="$compat_target" RUSTFLAGS="$compat_rustflags" \
        cargo test --locked ${cargo_profile_args[@]+"${cargo_profile_args[@]}"} \
        -p openfood-provider-live-checks --test compatibility -- --ignored --nocapture
}

run_dart() {
    local dart=${DART:-dart} consumer package_root
    package_root=$(openfood_native_path "$root/packages/dart")
    consumer="$work/dart"
    mkdir -p "$consumer"
    mkdir -p "$consumer/tests/fixtures/common"
    cp "$root/tests/fixtures/common/food.json" "$consumer/tests/fixtures/common/"
    cp "$root/tests/compatibility/dart/run.dart" "$consumer/run.dart"
    cat > "$consumer/pubspec.yaml" <<YAML
name: openfood_compatibility
publish_to: none
environment:
  sdk: '>=3.10.0 <4.0.0'
dependencies:
  openfood:
    path: $package_root/openfood
  openfood_off:
    path: $package_root/openfood_off
  openfood_usda:
    path: $package_root/openfood_usda
dependency_overrides:
  openfood:
    path: $package_root/openfood
YAML
    (
        cd "$consumer"
        "$dart" pub get >/dev/null
        OPENFOOD_DART_LIBRARY=$(openfood_native_path "$lib_dir/${lib_prefix}openfood_dart_bridge.$lib_suffix") \
        OPENFOOD_OFF_LIBRARY=$(openfood_native_path "$off_lib") \
        OPENFOOD_USDA_LIBRARY=$(openfood_native_path "$usda_lib") \
            "$dart" run run.dart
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
            "$maturin" build --locked ${cargo_profile_args[@]+"${cargo_profile_args[@]}"} \
            --interpreter "$python" --out "$py_work/wheels" >/dev/null
    )
    "$python" -m zipfile -e "$py_work/wheels/"openfood-*.whl "$py_work/packages"
    for p in off usda; do
        cp -R "$root/packages/python/openfood-$p/openfood_$p" "$py_work/packages/"
        mkdir -p "$py_work/packages/openfood_$p/_native"
        cp "$lib_dir/${lib_prefix}openfood_${p}_native.$lib_suffix" "$py_work/packages/openfood_$p/_native/"
    done
    PYTHONPATH=$(openfood_native_path "$py_work/packages") "$python" "$root/tests/compatibility/python/run.py"
}

run_javascript() {
    local tsc js_work platform
    tsc=$(command -v -- "${TSC:-tsc}")
    js_work="$work/javascript"
    mkdir -p "$js_work/node_modules"
    platform=$(node -e 'process.stdout.write(`${process.platform}-${process.arch}`)')
    for name in openfood openfood-off openfood-usda; do
        local pkg="$js_work/node_modules/$name"
        mkdir -p "$pkg/native/$platform"
        cp "$root/packages/javascript/$name/"{package.json,node.mjs,node.d.mts} "$pkg/"
        if [[ $name == openfood ]]; then
            cp "$lib_dir/${lib_prefix}openfood_javascript.$lib_suffix" "$pkg/native/$platform/openfood.node"
            "$tsc" --project "$root/packages/javascript/openfood/tsconfig.json" --outDir "$pkg/dist"
        else
            local prov=${name#openfood-}
            cp "$lib_dir/${lib_prefix}openfood_${prov}_native.$lib_suffix" "$pkg/native/$platform/"
        fi
    done
    cp "$root/tests/compatibility/javascript/run.mjs" "$js_work/run.mjs"
    node "$js_work/run.mjs"
}

run_swift() {
    local swiftc swift_work generated
    local bridge_linker_args=()
    swiftc=${SWIFTC:-swiftc}
    swift_work="$work/swift"
    generated="$swift_work/generated"
    mkdir -p "$generated"
    "$bindgen" generate "$uniffi_lib" \
        --language swift --out-dir "$generated" --no-format
    local modulemap="$generated/OpenFoodBridgeFFI.modulemap"
    if [[ $native_os == osx ]]; then
        bridge_linker_args=(-Xlinker -install_name -Xlinker @rpath/libOpenFoodBridge.dylib)
    fi
    "$swiftc" -swift-version 6 -parse-as-library -emit-library -emit-module \
        -module-name OpenFoodBridge -emit-module-path "$generated/OpenFoodBridge.swiftmodule" \
        -I "$generated" -Xcc "-fmodule-map-file=$modulemap" \
        -L "$lib_dir" -lopenfood_uniffi -Xlinker -rpath -Xlinker "$lib_dir" \
        ${bridge_linker_args[@]+"${bridge_linker_args[@]}"} \
        "$generated/OpenFoodBridge.swift" -o "$generated/libOpenFoodBridge.$lib_suffix"
    "$swiftc" -swift-version 6 -warnings-as-errors -parse-as-library \
        -emit-module -module-name OpenFood -emit-module-path "$generated/OpenFood.swiftmodule" \
        -I "$generated" -Xcc "-fmodule-map-file=$modulemap" \
        -emit-library -static "$root/packages/swift/openfood/Sources/OpenFood/"*.swift \
        -o "$generated/libOpenFood.a"

    for prov in Off Usda; do
        local lower
        lower=$(printf '%s' "$prov" | tr '[:upper:]' '[:lower:]')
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
        -L "$generated" -L "$lib_dir" \
        -lOpenFoodOff -lOpenFoodUsda -lOpenFood -lOpenFoodBridge \
        -lopenfood_off_native -lopenfood_usda_native -lopenfood_uniffi \
        -Xlinker -rpath -Xlinker "$generated" -Xlinker -rpath -Xlinker "$lib_dir" \
        "$root/tests/compatibility/swift/run.swift" -o "$swift_work/compat-swift"
    if [[ $native_os == osx ]]; then
        local expected_arch actual_arch install_id binary
        expected_arch=$(uname -m)
        install_id=$(xcrun otool -D "$generated/libOpenFoodBridge.$lib_suffix" | tail -n 1 | tr -d '[:space:]')
        if [[ $install_id != '@rpath/libOpenFoodBridge.dylib' ]]; then
            printf 'Unexpected libOpenFoodBridge install name: %s\n' "$install_id" >&2
            exit 1
        fi
        for binary in "$uniffi_lib" "$off_lib" "$usda_lib" "$generated/libOpenFoodBridge.$lib_suffix" "$swift_work/compat-swift"; do
            actual_arch=$(xcrun lipo -archs "$binary" | tr -d '\r')
            if [[ $actual_arch != "$expected_arch" ]]; then
                printf 'Expected %s Mach-O binary for %s, found %s\n' "$expected_arch" "$binary" "$actual_arch" >&2
                exit 1
            fi
        done
    fi
    "$swift_work/compat-swift"
}

run_jvm() {
    : "${JNA_JAR:?Set JNA_JAR}"
    : "${COROUTINES_JAR:?Set COROUTINES_JAR}"
    : "${SERIALIZATION_JSON_JAR:?Set SERIALIZATION_JSON_JAR}"
    : "${SERIALIZATION_CORE_JAR:?Set SERIALIZATION_CORE_JAR}"
    : "${SERIALIZATION_PLUGIN:?Set SERIALIZATION_PLUGIN}"
    local java=${JAVA:-java} kotlinc=${KOTLINC:-kotlinc} jvm_work separator=:
    if [[ $native_os == win ]]; then separator=';'; fi
    jvm_work="$work/jvm"
    mkdir -p "$jvm_work/gen" "$jvm_work/res/$jna_resource" "$jvm_work/classes"
    "$bindgen" generate "$uniffi_lib" \
        --language kotlin --out-dir "$jvm_work/gen" --no-format
    cp "$off_lib" "$usda_lib" "$jvm_work/res/$jna_resource/"
    local deps
    deps=$(openfood_native_path "$JNA_JAR")$separator$(openfood_native_path "$COROUTINES_JAR")$separator$(openfood_native_path "$SERIALIZATION_JSON_JAR")$separator$(openfood_native_path "$SERIALIZATION_CORE_JAR")
    "$kotlinc" \
        "$jvm_work/gen/org/openfood/sdk/internal/bridge/openfood_uniffi.kt" \
        "$root/packages/jvm/openfood/src/main/kotlin/org/openfood/sdk/"*.kt \
        "$root/packages/jvm/openfood-off/src/main/kotlin/org/openfood/sdk/off/"*.kt \
        "$root/packages/jvm/openfood-usda/src/main/kotlin/org/openfood/sdk/usda/"*.kt \
        "$root/tests/compatibility/jvm/CompatibilityRunner.kt" \
        -jvm-target 17 -Werror -classpath "$deps" -Xplugin="$(openfood_native_path "$SERIALIZATION_PLUGIN")" \
        -include-runtime -d "$jvm_work/compat.jar"
    "$java" -Djna.library.path="$(openfood_native_path "$lib_dir")" \
        -cp "$(openfood_native_path "$jvm_work/compat.jar")$separator$(openfood_native_path "$jvm_work/res")$separator$deps" CompatibilityRunnerKt
}

run_dotnet() {
    local dotnet=${DOTNET:-dotnet} dn_work
    if [[ ${OPENFOOD_M12_DOTNET:-} == 1 ]]; then
        source scripts/test/m12-dotnet.sh
        m12_verify_dotnet "$dotnet"
    fi
    dn_work="$work/dotnet"
    mkdir -p "$dn_work/bin" "$dn_work/artifacts" "$dn_work/dotnet-home" "$dn_work/nuget"
    export DOTNET_CLI_HOME="$dn_work/dotnet-home" NUGET_PACKAGES="$dn_work/nuget"
    export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_GENERATE_ASPNET_CERTIFICATE=false DOTNET_NOLOGO=1
    "$dotnet" build "$root/tests/compatibility/dotnet/Compatibility.csproj" --configuration Release \
        --artifacts-path "$dn_work/artifacts" --output "$dn_work/bin" --verbosity quiet
    mkdir -p "$dn_work/bin/runtimes/$native_rid/native"
    cp "$lib_dir/${lib_prefix}openfood_csharp.$lib_suffix" "$off_lib" "$usda_lib" "$dn_work/bin/"
    cp "$lib_dir/${lib_prefix}openfood_csharp.$lib_suffix" "$off_lib" "$usda_lib" "$dn_work/bin/runtimes/$native_rid/native/"
    "$dotnet" "$dn_work/bin/Compatibility.dll"
}

for target in "${targets[@]}"; do
    "run_${target}"
done
