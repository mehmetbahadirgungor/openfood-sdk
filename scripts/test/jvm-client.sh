#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
: "${JNA_JAR:?Set JNA_JAR to the absolute path of the JNA jar}"
: "${COROUTINES_JAR:?Set COROUTINES_JAR to the absolute path of the coroutines jar}"
: "${SERIALIZATION_JSON_JAR:?Set SERIALIZATION_JSON_JAR to the absolute path of the Kotlin JSON runtime jar}"
: "${SERIALIZATION_CORE_JAR:?Set SERIALIZATION_CORE_JAR to the absolute path of the Kotlin serialization runtime jar}"
: "${SERIALIZATION_PLUGIN:?Set SERIALIZATION_PLUGIN to the absolute path of the Kotlin serialization compiler plugin}"
java=$(command -v -- "${JAVA:-java}")
separator=:
case "$(uname -s)" in
    Linux) library=libopenfood_uniffi.so ;;
    Darwin) library=libopenfood_uniffi.dylib ;;
    MINGW*|MSYS*|CYGWIN*) library=openfood_uniffi.dll; separator=';' ;;
    *) printf '%s\n' 'Unsupported JVM client check host.' >&2; exit 1 ;;
esac

cargo build --locked --release -p openfood-uniffi
cargo build --locked -p openfood-uniffi --features bindgen --bin openfood-bindgen
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
"$target/debug/openfood-bindgen" generate "$target/release/$library" --language kotlin --out-dir "$work" --no-format

source=packages/jvm/openfood/src
dependencies="$JNA_JAR$separator$COROUTINES_JAR$separator$SERIALIZATION_JSON_JAR$separator$SERIALIZATION_CORE_JAR"
"${KOTLINC:-kotlinc}" "$work/org/openfood/sdk/internal/bridge/openfood_uniffi.kt" \
    "$source/main/kotlin/org/openfood/sdk/"*.kt "$source/test/kotlin/org/openfood/sdk/ClientConsumer.kt" \
    -jvm-target 17 -Werror -classpath "$dependencies" -Xplugin="$SERIALIZATION_PLUGIN" \
    -include-runtime -d "$work/client.jar"
classpath="$work/client.jar$separator$dependencies"
"${JAVAC:-javac}" --release 17 -Werror -classpath "$classpath" -d "$work" "$source/test/java/ClientConsumer.java"
(
    export PATH="$work"
    if command -v cargo >/dev/null || command -v rustc >/dev/null || command -v rustup >/dev/null; then
        printf '%s\n' 'Rust tooling must be absent from the JVM consumer PATH.' >&2
        exit 1
    fi
    "$java" -Djna.library.path="$target/release" -cp "$classpath" \
        org.openfood.sdk.ClientConsumerKt tests/fixtures/common/food.json
    "$java" -Djna.library.path="$target/release" -cp "$work$separator$classpath" ClientConsumer
)
