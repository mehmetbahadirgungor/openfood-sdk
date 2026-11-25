#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
: "${JNA_JAR:?set JNA_JAR to the absolute path of JNA 5.17.0}"
: "${COROUTINES_JAR:?set COROUTINES_JAR to the absolute path of Kotlin coroutines}"
java="$(command -v java)"
cd "$root"
cargo build --locked --target-dir "$work/target"
library="$work/target/debug/libopenfood_poc_uniffi.so"
"$work/target/debug/generate" generate --library "$library" --language kotlin \
  --out-dir "$work/generated" --no-format
bindings="$work/generated/uniffi/openfood_poc_uniffi/openfood_poc_uniffi.kt"
classpath="$work/consumer.jar:$JNA_JAR:$COROUTINES_JAR"
kotlinc -cp "$JNA_JAR:$COROUTINES_JAR" "$bindings" CallbackHandles.kt Consumer.kt -include-runtime -d "$work/consumer.jar"
javac -cp "$classpath" -d "$work" JavaConsumer.java
PATH="$work" "$java" -Djna.library.path="$(dirname "$library")" -cp "$classpath" poc.ConsumerKt
PATH="$work" "$java" -Djna.library.path="$(dirname "$library")" -cp "$work:$classpath" poc.JavaConsumer
