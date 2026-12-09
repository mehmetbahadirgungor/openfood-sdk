#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.."
root=$PWD
tools="$root/target/openfood-tools"

usage() {
    cat <<'USAGE'
Usage: scripts/test/coverage/measure_bridge_coverage.sh [TARGET...]

Measure isolated `cargo llvm-cov --no-cfg-coverage --release` line coverage for
foreign-harness Rust bridges against their real host-language test suites and
enforce the >= 80% threshold on the full native source inventory.

Targets (default: all):
  all         Run all four foreign-harness bridge coverage measurements
  csharp      Measure `openfood-csharp` via csharp-bridge.sh + csharp-client.sh
  uniffi      Measure `openfood-uniffi` via swift-uniffi.sh + jvm-client.sh
  python      Measure `openfood-python` via python.sh --providers
  javascript  Measure `openfood-javascript` via javascript-native.sh --providers

Tool environment overrides (resolved from env -> PATH -> target/openfood-tools):
  DOTNET_ROOT, DOTNET
  SWIFT, SWIFTC (optional Linux compat libs via SWIFT_COMPAT_LIBDIR)
  JAVA, JAVAC, KOTLINC, JNA_JAR, COROUTINES_JAR, SERIALIZATION_JSON_JAR,
  SERIALIZATION_CORE_JAR, SERIALIZATION_PLUGIN
  PYTHON, MATURIN, AUDITWHEEL
  TSC, WASM_BINDGEN

Requires Linux x86_64 and `cargo-llvm-cov`.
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
    if [[ -z $resolved ]]; then
        resolved=$(command -v -- "$cmd_name" 2>/dev/null || true)
    fi
    if [[ -z $resolved && -n $fallback && -x $fallback ]]; then
        resolved=$fallback
    fi
    if [[ -z $resolved ]]; then
        printf 'Missing prerequisite: %s. Set %s or install %s on PATH.\n' "$label" "$var_name" "$cmd_name" >&2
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
    if [[ -f $fallback ]]; then
        printf '%s\n' "$fallback"
        return 0
    fi
    printf 'Missing prerequisite: %s. Set %s to the required file.\n' "$label" "$var_name" >&2
    exit 1
}

require_base_tools() {
    if [[ $(uname -s) != Linux || $(uname -m) != x86_64 ]]; then
        printf 'Foreign-harness bridge coverage scripts target Linux x86_64.\n' >&2
        exit 1
    fi
    if ! command -v cargo >/dev/null || ! cargo llvm-cov --version >/dev/null 2>&1; then
        printf 'Missing prerequisite: cargo and cargo-llvm-cov.\n' >&2
        exit 1
    fi
}

targets=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        all|csharp|uniffi|python|javascript)
            targets+=("$1")
            ;;
        *)
            printf 'Unknown target: %s\n' "$1" >&2
            usage >&2
            exit 2
            ;;
    esac
    shift
done

if [[ ${#targets[@]} -eq 0 ]]; then
    targets=(all)
fi

run_csharp=false
run_uniffi=false
run_python=false
run_javascript=false
for t in "${targets[@]}"; do
    case "$t" in
        all)
            run_csharp=true
            run_uniffi=true
            run_python=true
            run_javascript=true
            ;;
        csharp) run_csharp=true ;;
        uniffi) run_uniffi=true ;;
        python) run_python=true ;;
        javascript) run_javascript=true ;;
    esac
done

require_base_tools

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

report_bridge() {
    local bridge=$1
    local lcov="$work/$bridge.lcov"
    cargo llvm-cov report --release -p "openfood-$bridge" --lcov --output-path "$lcov"
    python3 scripts/test/coverage/measure_rust_prod_coverage.py --lcov-file "$lcov" --bridge "$bridge"
}

measure_csharp() {
    DOTNET=$(resolve_exe DOTNET dotnet "$tools/dotnet-10.0.404/dotnet" ".NET SDK (dotnet)")
    DOTNET_ROOT=${DOTNET_ROOT:-$(cd -- "$(dirname -- "$DOTNET")" && pwd)}
    export DOTNET DOTNET_ROOT

    echo "=== Bridge 1: openfood-csharp (min 80% lines) ==="
    local t="$work/target-csharp"
    mkdir -p "$t"
    (
        export CARGO_TARGET_DIR="$t"
        eval "$(cargo llvm-cov show-env --sh --no-cfg-coverage)"
        cargo llvm-cov clean --workspace
        bash scripts/test/csharp-bridge.sh
        bash scripts/test/csharp-client.sh
        report_bridge csharp
    )
}

measure_uniffi() {
    local swift_compat="$tools/swift-6.4.3/compat/usr/lib/x86_64-linux-gnu"
    SWIFT=$(resolve_exe SWIFT swift "$tools/swift-6.4.3/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin/swift" "Swift toolchain")
    SWIFTC=$(resolve_exe SWIFTC swiftc "$tools/swift-6.4.3/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin/swiftc" "Swift compiler (swiftc)")
    JAVA=$(resolve_exe JAVA java "" "Java runtime")
    JAVAC=$(resolve_exe JAVAC javac "" "Java compiler (javac)")
    KOTLINC=$(resolve_exe KOTLINC kotlinc "$tools/jvm/kotlinc/bin/kotlinc" "Kotlin compiler (kotlinc)")
    JNA_JAR=$(resolve_file JNA_JAR "$tools/jvm/jna-5.17.0.jar" "JNA jar")
    COROUTINES_JAR=$(resolve_file COROUTINES_JAR "$tools/jvm/kotlinc/lib/kotlinx-coroutines-core-jvm.jar" "kotlinx-coroutines-core-jvm jar")
    SERIALIZATION_JSON_JAR=$(resolve_file SERIALIZATION_JSON_JAR "$tools/jvm/kotlinx-serialization-json-jvm-1.9.0.jar" "kotlinx-serialization-json-jvm jar")
    SERIALIZATION_CORE_JAR=$(resolve_file SERIALIZATION_CORE_JAR "$tools/jvm/kotlinx-serialization-core-jvm-1.9.0.jar" "kotlinx-serialization-core-jvm jar")
    SERIALIZATION_PLUGIN=$(resolve_file SERIALIZATION_PLUGIN "$tools/jvm/kotlinc/lib/kotlinx-serialization-compiler-plugin.jar" "kotlinx-serialization-compiler-plugin jar")
    export SWIFT SWIFTC JAVA JAVAC KOTLINC JNA_JAR COROUTINES_JAR SERIALIZATION_JSON_JAR SERIALIZATION_CORE_JAR SERIALIZATION_PLUGIN
    if [[ -d ${SWIFT_COMPAT_LIBDIR:-$swift_compat} ]]; then
        export LD_LIBRARY_PATH="${SWIFT_COMPAT_LIBDIR:-$swift_compat}${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    fi

    echo "=== Bridge 2: openfood-uniffi (min 80% lines) ==="
    local t="$work/target-uniffi"
    mkdir -p "$t"
    (
        export CARGO_TARGET_DIR="$t"
        eval "$(cargo llvm-cov show-env --sh --no-cfg-coverage)"
        cargo llvm-cov clean --workspace
        bash scripts/test/swift-uniffi.sh
        bash scripts/test/jvm-client.sh
        report_bridge uniffi
    )
}

measure_python() {
    PYTHON=$(resolve_exe PYTHON python3 "$tools/python-packaging/bin/python" "Python 3")
    MATURIN=$(resolve_exe MATURIN maturin "$tools/python-packaging/bin/maturin" "maturin 1.10.2")
    AUDITWHEEL=$(resolve_exe AUDITWHEEL auditwheel "$tools/python-packaging/bin/auditwheel" "auditwheel")
    export PYTHON MATURIN AUDITWHEEL

    echo "=== Bridge 3: openfood-python (min 80% lines) ==="
    local t="$work/target-python"
    mkdir -p "$t"
    (
        export CARGO_TARGET_DIR="$t"
        eval "$(cargo llvm-cov show-env --sh --no-cfg-coverage)"
        cargo llvm-cov clean --workspace
        bash scripts/test/python.sh --providers
        report_bridge python
    )
}

measure_javascript() {
    TSC=$(resolve_exe TSC tsc "" "TypeScript compiler (tsc 5.9.3)")
    WASM_BINDGEN=$(resolve_exe WASM_BINDGEN wasm-bindgen "$tools/wasm-bindgen-0.2.130/bin/wasm-bindgen" "wasm-bindgen 0.2.130")
    export TSC WASM_BINDGEN

    echo "=== Bridge 4: openfood-javascript (min 80% lines) ==="
    local t="$work/target-js"
    mkdir -p "$t"
    (
        export CARGO_TARGET_DIR="$t"
        eval "$(cargo llvm-cov show-env --sh --no-cfg-coverage)"
        cargo llvm-cov clean --workspace
        bash scripts/test/javascript-native.sh --providers
        report_bridge javascript
    )
}

if $run_csharp; then measure_csharp; fi
if $run_uniffi; then measure_uniffi; fi
if $run_python; then measure_python; fi
if $run_javascript; then measure_javascript; fi
