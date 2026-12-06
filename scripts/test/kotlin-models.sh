#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
: "${SERIALIZATION_JSON_JAR:?Set SERIALIZATION_JSON_JAR to the absolute path of the Kotlin JSON runtime jar}"
: "${SERIALIZATION_CORE_JAR:?Set SERIALIZATION_CORE_JAR to the absolute path of the Kotlin serialization runtime jar}"
: "${SERIALIZATION_PLUGIN:?Set SERIALIZATION_PLUGIN to the absolute path of the Kotlin serialization compiler plugin}"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
source=packages/jvm/openfood/src
separator=:
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) separator=';' ;; esac
dependencies="$SERIALIZATION_JSON_JAR$separator$SERIALIZATION_CORE_JAR"
"${KOTLINC:-kotlinc}" "$source/main/kotlin/org/openfood/sdk/"{Wire,Food,Nutrition,Query,Error,Result}.kt \
    "$source/test/kotlin/org/openfood/sdk/ModelConsumer.kt" -jvm-target 17 -Werror \
    -classpath "$dependencies" -Xplugin="$SERIALIZATION_PLUGIN" -include-runtime -d "$work/models.jar"
classpath="$work/models.jar$separator$dependencies"
"${JAVAC:-javac}" --release 17 -Werror -classpath "$classpath" -d "$work" "$source/test/java/ModelConsumer.java"
"${JAVA:-java}" -cp "$classpath" org.openfood.sdk.ModelConsumerKt tests/fixtures/common/food.json
"${JAVA:-java}" -cp "$work$separator$classpath" ModelConsumer
