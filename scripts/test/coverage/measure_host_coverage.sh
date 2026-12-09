#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.."
root=$PWD
tools="$root/target/openfood-tools"

usage() {
    cat <<'USAGE'
Usage: scripts/test/coverage/measure_host_coverage.sh [SDK...]

Measure Linux x86_64 host-SDK production line/statement coverage (excluding
generated bindings/bridges and test suites) and enforce the >= 80% threshold.

SDK targets (default: all):
  all     Run all five host SDKs covered by this harness (Python, Swift, JVM, C#, Dart)
  python  Measure Python (`openfood`, `openfood_off`, `openfood_usda`) via coverage.py
  swift   Measure Swift (`Sources/OpenFood/*.swift`) via swiftc + llvm-cov
  jvm     Measure JVM (`openfood`, `openfood-off`, `openfood-usda`) via JaCoCo 0.8.14
  csharp  Measure C# (`OpenFood`, `OpenFood.Off`, `OpenFood.Usda`) via dotnet-coverage
  dart    Measure Dart (`packages/dart/openfood/lib/`, excl. generated) via dart test

JavaScript/Browser coverage is measured separately by:
  python3 scripts/test/coverage/measure_js_coverage.py

Tool environment overrides (resolved from env -> PATH -> target/openfood-tools):
  PYTHON (with `coverage` installed), MATURIN, AUDITWHEEL
  SWIFTC, SWIFT_LLVM_COV, SWIFT_LLVM_PROFDATA (optional SWIFT_COMPAT_LIBDIR)
  JAVA, JAVAC, KOTLINC, KOTLIN_STDLIB, JNA_JAR, COROUTINES_JAR,
  SERIALIZATION_JSON_JAR, SERIALIZATION_CORE_JAR, SERIALIZATION_PLUGIN,
  JACOCO_AGENT, JACOCO_CLI
  DOTNET_ROOT, DOTNET, DOTNET_COV
  DART
USAGE
}

resolve_exe() {
    local var_name=$1 cmd_name=$2 fallback=$3 label=$4
    local val=${!var_name:-} resolved=''
    if [[ -n $val ]]; then
        if [[ $val == */* ]]; then
            [[ -x $val ]] && resolved=$val
        else
            resolved=$(command -v -- "$val" 2>/dev/null || true)
        fi
        if [[ -z $resolved ]]; then
            printf 'Configured %s is not executable (%s).\n' "$var_name" "$label" >&2
            exit 1
        fi
    fi
    if [[ -z $resolved && -n $cmd_name ]]; then
        resolved=$(command -v -- "$cmd_name" 2>/dev/null || true)
    fi
    if [[ -z $resolved && -n $fallback && -x $fallback ]]; then
        resolved=$fallback
    fi
    if [[ -z $resolved ]]; then
        printf 'Missing prerequisite: %s. Set %s or install %s on PATH.\n' "$label" "$var_name" "${cmd_name:-$label}" >&2
        exit 1
    fi
    printf '%s\n' "$resolved"
}

resolve_file() {
    local var_name=$1 fallback=$2 label=$3
    local val=${!var_name:-}
    if [[ -n $val ]]; then
        if [[ -f $val ]]; then
            printf '%s\n' "$val"
            return 0
        fi
        printf 'Configured %s=%s does not exist (%s).\n' "$var_name" "$val" "$label" >&2
        exit 1
    fi
    if [[ -n $fallback && -f $fallback ]]; then
        printf '%s\n' "$fallback"
        return 0
    fi
    printf 'Missing prerequisite: %s. Set %s to the required file.\n' "$label" "$var_name" >&2
    exit 1
}

if [[ $(uname -s) != Linux || $(uname -m) != x86_64 ]]; then
    printf 'The host SDK coverage harness targets Linux x86_64.\n' >&2
    exit 1
fi
if ! command -v cargo >/dev/null; then
    printf 'Missing prerequisite: Rust cargo toolchain.\n' >&2
    exit 1
fi

targets=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        all|python|swift|jvm|csharp|dart)
            targets+=("$1")
            ;;
        *)
            printf 'Unknown SDK target: %s\n' "$1" >&2
            usage >&2
            exit 2
            ;;
    esac
    shift
done

if [[ ${#targets[@]} -eq 0 ]]; then
    targets=(all)
fi

run_python=false
run_swift=false
run_jvm=false
run_csharp=false
run_dart=false
for t in "${targets[@]}"; do
    case "$t" in
        all)
            run_python=true
            run_swift=true
            run_jvm=true
            run_csharp=true
            run_dart=true
            ;;
        python) run_python=true ;;
        swift) run_swift=true ;;
        jvm) run_jvm=true ;;
        csharp) run_csharp=true ;;
        dart) run_dart=true ;;
    esac
done

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

measure_python() (
    PYTHON=$(resolve_exe PYTHON python3 "$tools/python-packaging/bin/python" "Python 3")
    MATURIN=$(resolve_exe MATURIN maturin "$tools/python-packaging/bin/maturin" "maturin 1.10.2")
    AUDITWHEEL=$(resolve_exe AUDITWHEEL auditwheel "$tools/python-packaging/bin/auditwheel" "auditwheel")
    if ! "$PYTHON" -c 'import coverage' >/dev/null 2>&1; then
        printf 'Missing prerequisite: Python `coverage` module in %s.\n' "$PYTHON" >&2
        exit 1
    fi

    echo "=== 1. Python SDK Coverage (min 80% statements) ==="
    (
        local py_work="$work/py" py py_cov_dir t pkg site
        mkdir -p "$py_work/wheels" "$py_work/raw" "$py_work/staging" "$py_work/covmod"
        "$PYTHON" -m venv "$py_work/venv"
        py="$py_work/venv/bin/python"
        py_cov_dir=$("$PYTHON" -c 'import coverage, pathlib; print(pathlib.Path(coverage.__file__).resolve().parent)')
        cp -R "$py_cov_dir" "$py_work/covmod/coverage"
        export PYTHONPATH="$py_work/covmod"
        (cd packages/python/openfood && "$MATURIN" build --locked --release --interpreter "$py" --out "$py_work/wheels" >/dev/null)
        cargo build --locked --release -p openfood-off-native -p openfood-usda-native
        t=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
        for provider in off usda; do
            pkg="$py_work/staging/openfood-$provider"
            cp -R "packages/python/openfood-$provider" "$pkg"
            mkdir -p "$pkg/openfood_$provider/_native"
            cp "$t/release/libopenfood_${provider}_native.so" "$pkg/openfood_$provider/_native/"
            "$PYTHON" -m pip wheel --no-index --no-deps --no-build-isolation --wheel-dir "$py_work/raw" "$pkg" >/dev/null
            "$AUDITWHEEL" repair --plat manylinux_2_34_x86_64 --wheel-dir "$py_work/wheels" "$py_work/raw/openfood_${provider}-"*.whl >/dev/null
        done
        "$py" -m pip install --no-index --find-links "$py_work/wheels" openfood openfood-off openfood-usda >/dev/null
        site=$("$py" -c 'import openfood, pathlib; print(pathlib.Path(openfood.__file__).resolve().parent.parent)')
        export COVERAGE_FILE="$py_work/.coverage"
        OPENFOOD_OFF_LIBRARY="$t/release/libopenfood_off_native.so" \
        OPENFOOD_USDA_LIBRARY="$t/release/libopenfood_usda_native.so" \
            "$py" -m coverage run --source="$site/openfood,$site/openfood_off,$site/openfood_usda" \
            -m unittest discover -s "$root/packages/python/openfood/tests" >/dev/null
        "$py" -m coverage run -a --source="$site/openfood,$site/openfood_off,$site/openfood_usda" \
            "$root/examples/python/pantry.py" >/dev/null
        "$py" -m coverage run -a --source="$site/openfood,$site/openfood_off,$site/openfood_usda" \
            "$root/packages/python/tests/provider_wheels.py" both >/dev/null
        "$py" -m coverage report --show-missing
        "$py" -m coverage json -o "$py_work/report.json"
        python3 scripts/test/coverage/coverage_reports.py python "$py_work/report.json" "$site"
    )
)

measure_swift() (
    local swift_dir swift_compat="$tools/swift-6.4.3/compat/usr/lib/x86_64-linux-gnu"
    SWIFTC=$(resolve_exe SWIFTC swiftc "$tools/swift-6.4.3/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin/swiftc" "Swift compiler (swiftc)")
    swift_dir=$(cd -- "$(dirname -- "$SWIFTC")" && pwd)
    SWIFT_LLVM_COV=$(resolve_exe SWIFT_LLVM_COV "$swift_dir/llvm-cov" "" "Swift llvm-cov")
    SWIFT_LLVM_PROFDATA=$(resolve_exe SWIFT_LLVM_PROFDATA "$swift_dir/llvm-profdata" "" "Swift llvm-profdata")
    if [[ -d ${SWIFT_COMPAT_LIBDIR:-$swift_compat} ]]; then
        export LD_LIBRARY_PATH="${SWIFT_COMPAT_LIBDIR:-$swift_compat}${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    fi

    echo "=== 2. Swift SDK Coverage (min 80% lines) ==="
    (
        local sw="$work/swift" t mmap kind module native symbol provider_dir
        mkdir -p "$sw/generated"
        cargo build --locked --release -p openfood-uniffi -p openfood-off-native -p openfood-usda-native
        cargo build --locked -p openfood-uniffi --features bindgen --bin openfood-bindgen
        t=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
        "$t/debug/openfood-bindgen" generate "$t/release/libopenfood_uniffi.so" --language swift --out-dir "$sw/generated" --no-format
        mmap="$sw/generated/OpenFoodBridgeFFI.modulemap"
        "$SWIFTC" -swift-version 6 -parse-as-library -emit-library -emit-module \
            -module-name OpenFoodBridge -emit-module-path "$sw/generated/OpenFoodBridge.swiftmodule" \
            -I "$sw/generated" -Xcc "-fmodule-map-file=$mmap" \
            -L "$t/release" -lopenfood_uniffi -Xlinker -rpath -Xlinker "$t/release" \
            "$sw/generated/OpenFoodBridge.swift" -o "$sw/generated/libOpenFoodBridge.so"
        "$SWIFTC" -swift-version 6 -warnings-as-errors -parse-as-library \
            -profile-generate -profile-coverage-mapping \
            -emit-module -module-name OpenFood -emit-module-path "$sw/generated/OpenFood.swiftmodule" \
            -I "$sw/generated" -Xcc "-fmodule-map-file=$mmap" \
            -emit-library -static "$root/packages/swift/openfood/Sources/OpenFood/"*.swift -o "$sw/generated/libOpenFood.a"
        for kind in off usda; do
            case "$kind" in
                off) module=OpenFoodOff ;;
                usda) module=OpenFoodUsda ;;
            esac
            native="${module}Native"
            provider_dir="$sw/generated/$native"
            symbol="openfood_${kind}_native_path_v1"
            mkdir -p "$provider_dir"
            printf 'const char *%s(void);\n' "$symbol" > "$provider_dir/provider.h"
            printf 'module %s { header "provider.h" export * }\n' "$native" > "$provider_dir/module.modulemap"
            "$SWIFTC" -swift-version 6 -warnings-as-errors -parse-as-library \
                -profile-generate -profile-coverage-mapping -emit-module -module-name "$module" \
                -emit-module-path "$sw/generated/$module.swiftmodule" \
                -I "$sw/generated" -Xcc "-fmodule-map-file=$mmap" \
                -emit-library -static "$root/packages/swift/openfood-$kind/Sources/$module/"*.swift \
                -o "$sw/generated/lib$module.a"
        done
        "$SWIFTC" -swift-version 6 -warnings-as-errors -parse-as-library \
            -profile-generate \
            -I "$sw/generated" -Xcc "-fmodule-map-file=$mmap" \
            -L "$sw/generated" -lOpenFood -lOpenFoodBridge -Xlinker -rpath -Xlinker "$sw/generated" \
            "$root/packages/swift/openfood/Tests/model_consumer.swift" -o "$sw/swift-models"
        "$SWIFTC" -swift-version 6 -warnings-as-errors -parse-as-library \
            -profile-generate \
            -I "$sw/generated" -Xcc "-fmodule-map-file=$mmap" \
            -L "$sw/generated" -lOpenFood -lOpenFoodBridge -Xlinker -rpath -Xlinker "$sw/generated" \
            "$root/packages/swift/openfood/Tests/client_consumer.swift" -o "$sw/swift-client"
        "$SWIFTC" -swift-version 6 -warnings-as-errors -parse-as-library -profile-generate \
            -I "$sw/generated" -Xcc "-fmodule-map-file=$mmap" \
            -L "$sw/generated" -lOpenFoodOff -lOpenFoodUsda -lOpenFood -lOpenFoodBridge \
            -L "$t/release" -lopenfood_off_native -lopenfood_usda_native \
            -Xlinker -rpath -Xlinker "$sw/generated" -Xlinker -rpath -Xlinker "$t/release" \
            "$root/packages/swift/tests/installed_providers.swift" -o "$sw/swift-providers"
        LLVM_PROFILE_FILE="$sw/models.profraw" "$sw/swift-models" tests/fixtures/common/food.json >/dev/null
        OPENFOOD_FIXTURE_PATH="$root/tests/fixtures/common/food.json" \
            LLVM_PROFILE_FILE="$sw/client.profraw" "$sw/swift-client" >/dev/null
        OPENFOOD_FIXTURE_HTTPS_URL=https://127.0.0.1:9 \
            LLVM_PROFILE_FILE="$sw/providers.profraw" "$sw/swift-providers"
        "$SWIFT_LLVM_PROFDATA" merge -sparse "$sw/"*.profraw -o "$sw/swift.profdata"
        "$SWIFT_LLVM_COV" export --summary-only -instr-profile="$sw/swift.profdata" "$sw/swift-client" \
            -object="$sw/swift-models" -object="$sw/swift-providers" \
            -ignore-filename-regex='Tests/|/tests/|OpenFoodBridge\.swift' > "$sw/summary.json"
        python3 scripts/test/coverage/coverage_reports.py swift "$sw/summary.json"
    )
)

measure_jvm() (
    local kotlinc_home
    KOTLINC=$(resolve_exe KOTLINC kotlinc "$tools/jvm/kotlinc/bin/kotlinc" "Kotlin compiler (kotlinc)")
    JAVA=$(resolve_exe JAVA java "" "Java runtime")
    JAVAC=$(resolve_exe JAVAC javac "" "Java compiler (javac)")
    kotlinc_home=$(cd -- "$(dirname -- "$KOTLINC")/.." && pwd)
    KOTLIN_STDLIB=$(resolve_file KOTLIN_STDLIB "$kotlinc_home/lib/kotlin-stdlib.jar" "kotlin-stdlib jar")
    JNA_JAR=$(resolve_file JNA_JAR "$tools/jvm/jna-5.17.0.jar" "JNA jar")
    COROUTINES_JAR=$(resolve_file COROUTINES_JAR "$tools/jvm/kotlinc/lib/kotlinx-coroutines-core-jvm.jar" "kotlinx-coroutines-core-jvm jar")
    SERIALIZATION_JSON_JAR=$(resolve_file SERIALIZATION_JSON_JAR "$tools/jvm/kotlinx-serialization-json-jvm-1.9.0.jar" "kotlinx-serialization-json-jvm jar")
    SERIALIZATION_CORE_JAR=$(resolve_file SERIALIZATION_CORE_JAR "$tools/jvm/kotlinx-serialization-core-jvm-1.9.0.jar" "kotlinx-serialization-core-jvm jar")
    SERIALIZATION_PLUGIN=$(resolve_file SERIALIZATION_PLUGIN "$tools/jvm/kotlinc/lib/kotlinx-serialization-compiler-plugin.jar" "kotlinx-serialization-compiler-plugin jar")
    JACOCO_AGENT=$(resolve_file JACOCO_AGENT "$tools/jvm/org.jacoco.agent-0.8.14-runtime.jar" "JaCoCo agent runtime jar")
    JACOCO_CLI=$(resolve_file JACOCO_CLI "$tools/jvm/org.jacoco.cli-0.8.14-nodeps.jar" "JaCoCo CLI jar")
    export KOTLINC JAVA JAVAC JNA_JAR COROUTINES_JAR SERIALIZATION_JSON_JAR SERIALIZATION_CORE_JAR SERIALIZATION_PLUGIN

    echo "=== 3. JVM SDK Coverage (JaCoCo, min 80% lines) ==="
    (
        local jv="$work/jvm" core_jar off_jar usda_jar deps tcp agent
        mkdir -p "$jv/test-classes" "$jv/prod-classes"
        bash scripts/package/jvm.sh "$jv/dist" >/dev/null
        core_jar=$(python3 scripts/test/coverage/coverage_reports.py jvm-artifact "$jv/dist" openfood)
        off_jar=$(python3 scripts/test/coverage/coverage_reports.py jvm-artifact "$jv/dist" openfood-off)
        usda_jar=$(python3 scripts/test/coverage/coverage_reports.py jvm-artifact "$jv/dist" openfood-usda)
        for j in "$core_jar" "$off_jar" "$usda_jar"; do
            unzip -qo "$j" "org/openfood/sdk/*" -d "$jv/prod-classes"
        done
        rm -rf "$jv/prod-classes/org/openfood/sdk/internal/bridge"
        deps="$core_jar:$off_jar:$usda_jar:$JNA_JAR:$COROUTINES_JAR:$SERIALIZATION_JSON_JAR:$SERIALIZATION_CORE_JAR:$KOTLIN_STDLIB"
        "$KOTLINC" "$root/packages/jvm/openfood/src/test/kotlin/org/openfood/sdk/ModelConsumer.kt" \
            "$root/packages/jvm/openfood/src/test/kotlin/org/openfood/sdk/ClientConsumer.kt" \
            -jvm-target 17 -Werror -Xfriend-paths="$core_jar" -classpath "$deps" -d "$jv/test-classes"
        "$JAVAC" --release 17 -Werror -classpath "$deps" -d "$jv/test-classes" \
            "$root/packages/jvm/openfood/src/test/java/ModelConsumer.java" \
            "$root/packages/jvm/openfood/src/test/java/ClientConsumer.java" \
            "$root/packages/jvm/tests/ProviderInstall.java" \
            "$root/packages/jvm/tests/OffInstall.java" \
            "$root/packages/jvm/tests/UsdaInstall.java" \
            "$root/packages/jvm/tests/BothInstall.java"
        tcp="$jv/test-classes:$deps"
        agent="-javaagent:$JACOCO_AGENT=destfile=$jv/jacoco.exec,includes=org.openfood.sdk.*"
        "$JAVA" "$agent" -Djna.nosys=true -Djna.tmpdir="$jv" -cp "$tcp" org.openfood.sdk.ModelConsumerKt tests/fixtures/common/food.json >/dev/null
        "$JAVA" "$agent" -Djna.nosys=true -Djna.tmpdir="$jv" -cp "$tcp" ModelConsumer >/dev/null
        "$JAVA" "$agent" -Djna.nosys=true -Djna.tmpdir="$jv" -cp "$tcp" org.openfood.sdk.ClientConsumerKt tests/fixtures/common/food.json >/dev/null
        "$JAVA" "$agent" -Djna.nosys=true -Djna.tmpdir="$jv" -cp "$tcp" ClientConsumer >/dev/null
        "$JAVA" "$agent" -Djna.nosys=true -Djna.tmpdir="$jv" -cp "$tcp" OffInstall >/dev/null
        "$JAVA" "$agent" -Djna.nosys=true -Djna.tmpdir="$jv" -cp "$tcp" UsdaInstall >/dev/null
        "$JAVA" "$agent" -Djna.nosys=true -Djna.tmpdir="$jv" -cp "$tcp" BothInstall >/dev/null
        "$JAVA" -jar "$JACOCO_CLI" report "$jv/jacoco.exec" --classfiles "$jv/prod-classes/org" --xml "$jv/jacoco.xml"
        python3 scripts/test/coverage/coverage_reports.py jvm "$jv/jacoco.xml"
    )
)

measure_csharp() (
    DOTNET=$(resolve_exe DOTNET dotnet "$tools/dotnet-10.0.404/dotnet" ".NET SDK (dotnet)")
    DOTNET_COV=$(resolve_exe DOTNET_COV dotnet-coverage "$tools/dotnet-coverage/dotnet-coverage" "dotnet-coverage")
    DOTNET_ROOT=${DOTNET_ROOT:-$(cd -- "$(dirname -- "$DOTNET")" && pwd)}
    export DOTNET DOTNET_ROOT

    echo "=== 4. C# SDK Coverage (min 80% lines) ==="
    (
        local cs="$work/cs" t dir mode constants projs p
        mkdir -p "$cs"
        export DOTNET_CLI_HOME="$cs/dotnet-home" NUGET_PACKAGES="$cs/nuget"
        export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_GENERATE_ASPNET_CERTIFICATE=false DOTNET_NOLOGO=1
        bash scripts/package/dotnet.sh "$cs/feed" >/dev/null
        t=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
        # Use ProjectReference + --artifacts-path so portable PDBs preserve line symbols cleanly.
        for mode_spec in "core::OpenFood/OpenFood.csproj" "off:OFF:OpenFood.Off/OpenFood.Off.csproj" "usda:USDA:OpenFood.Usda/OpenFood.Usda.csproj" "both:OFF;USDA:OpenFood.Off/OpenFood.Off.csproj OpenFood.Usda/OpenFood.Usda.csproj"; do
            IFS=: read -r mode constants projs <<< "$mode_spec"
            dir="$cs/$mode"
            mkdir -p "$dir"
            if [[ $mode == core ]]; then
                cp "$root/packages/dotnet/tests/client/Program.cs" "$dir/Program.cs"
            else
                cp "$root/packages/dotnet/tests/packages/ProviderConsumer.cs" "$dir/Program.cs"
            fi
            cat > "$dir/Consumer.csproj" <<PROJ
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net10.0</TargetFramework>
    <ImplicitUsings>enable</ImplicitUsings>
    <Nullable>enable</Nullable>
    <TreatWarningsAsErrors>true</TreatWarningsAsErrors>
    <DefineConstants>$constants</DefineConstants>
  </PropertyGroup>
  <ItemGroup>
PROJ
            for p in $projs; do
                printf '    <ProjectReference Include="%s/packages/dotnet/%s" />\n' "$root" "$p" >> "$dir/Consumer.csproj"
            done
            printf '  </ItemGroup>\n</Project>\n' >> "$dir/Consumer.csproj"
            "$DOTNET" restore "$dir/Consumer.csproj" --source "$cs/feed" --artifacts-path "$cs/art-$mode" -p:OpenFoodNativeDir="$t/release" >/dev/null
            "$DOTNET" build "$dir/Consumer.csproj" --no-restore --configuration Debug --artifacts-path "$cs/art-$mode" --output "$dir/bin" -p:OpenFoodNativeDir="$t/release" >/dev/null
            cp "$t/release/libopenfood_csharp.so" "$dir/bin/"
            mkdir -p "$dir/bin/runtimes/linux-x64/native"
            cp "$t/release/libopenfood_off_native.so" "$dir/bin/runtimes/linux-x64/native/"
            cp "$t/release/libopenfood_usda_native.so" "$dir/bin/runtimes/linux-x64/native/"
            "$DOTNET_COV" collect -f cobertura -o "$dir/cov.xml" "$DOTNET $dir/bin/Consumer.dll $root/tests/fixtures/common/food.json" >/dev/null
        done
        "$DOTNET" build "$root/packages/dotnet/tests/models/ModelConsumer.csproj" --configuration Debug \
            --artifacts-path "$cs/art-models" --output "$cs/models/bin" >/dev/null
        "$DOTNET_COV" collect -f cobertura -o "$cs/models/cov.xml" "$DOTNET $cs/models/bin/ModelConsumer.dll $root/tests/fixtures/common/food.json" >/dev/null
        python3 scripts/test/coverage/coverage_reports.py csharp "$cs"
    )
)

measure_dart() (
    DART=$(resolve_exe DART dart "" "Dart SDK (dart)")
    export DART
    python3 scripts/test/coverage/measure_dart_coverage.py
)

if $run_python; then measure_python; fi
if $run_swift; then measure_swift; fi
if $run_jvm; then measure_jvm; fi
if $run_csharp; then measure_csharp; fi
if $run_dart; then measure_dart; fi
