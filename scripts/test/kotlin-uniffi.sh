#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
kotlinc=${KOTLINC:-kotlinc}
java=$(command -v -- "${JAVA:-java}")
javac=${JAVAC:-javac}
: "${JNA_JAR:?Set JNA_JAR to the absolute path of the JNA jar}"
: "${COROUTINES_JAR:?Set COROUTINES_JAR to the absolute path of the coroutines jar}"
case "$(uname -s)" in
    Linux) library=libopenfood_uniffi.so ;;
    Darwin) library=libopenfood_uniffi.dylib ;;
    MINGW*|MSYS*|CYGWIN*) library=openfood_uniffi.dll ;;
    *) printf '%s\n' 'Unsupported JVM bridge check host.' >&2; exit 1 ;;
esac

cargo build --locked --release -p openfood-uniffi
cargo build --locked -p openfood-uniffi --features bindgen --bin openfood-bindgen
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
"$target/debug/openfood-bindgen" generate "$target/release/$library" \
    --language kotlin --out-dir "$work" --no-format

# Classpath separators depend on the JVM OS even when the shell is Bash.
separator=:
if [[ $library == *.dll ]]; then separator=';'; fi
dependencies="$JNA_JAR$separator$COROUTINES_JAR"
"$kotlinc" "$work/org/openfood/sdk/internal/bridge/openfood_uniffi.kt" \
    bindings/uniffi/tests/KotlinConsumer.kt -jvm-target 17 -Werror \
    -classpath "$dependencies" -include-runtime -d "$work/consumer.jar"
"$javac" --release 17 -Werror -classpath "$work/consumer.jar$separator$dependencies" \
    -d "$work" bindings/uniffi/tests/JavaConsumer.java
(
    export PATH="$work"
    if command -v cargo >/dev/null || command -v rustc >/dev/null || command -v rustup >/dev/null; then
        printf '%s\n' 'Rust tooling must be absent from the JVM consumer PATH.' >&2
        exit 1
    fi
    "$java" -Djna.library.path="$target/release" -cp "$work/consumer.jar$separator$dependencies" KotlinConsumerKt
    "$java" -Djna.library.path="$target/release" -cp "$work$separator$work/consumer.jar$separator$dependencies" JavaConsumer
)
