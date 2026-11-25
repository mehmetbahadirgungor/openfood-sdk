#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
: "${JNA_JAR:?set JNA_JAR to the absolute path of JNA 5.17.0}"
: "${COROUTINES_JAR:?set COROUTINES_JAR to the absolute path of Kotlin coroutines 1.8.0}"
java="$(command -v java)"
cd "$root"
cargo build --locked --target-dir "$work/target"
library="$work/target/debug/libopenfood_poc_uniffi.so"
"$work/target/debug/generate" generate --library "$library" --language kotlin \
  --out-dir "$work/generated" --no-format
bindings="$work/generated/uniffi/openfood_poc_uniffi/openfood_poc_uniffi.kt"
kotlinc -cp "$JNA_JAR:$COROUTINES_JAR" "$bindings" -d "$work/core.jar"
mkdir "$work/linux-x86-64"
cp "$library" "$work/linux-x86-64/"
jar --update --file "$work/core.jar" -C "$work" linux-x86-64
maven=(mvn -B -ntp "-Dmaven.repo.local=$work/repository")
"${maven[@]}" org.apache.maven.plugins:maven-install-plugin:3.1.4:install-file \
  "-Dfile=$work/core.jar" "-DpomFile=$root/maven-core.xml"
kotlin_stdlib="$(dirname "$(command -v kotlinc)")/../lib/kotlin-stdlib.jar"
for entry in "off OffProvider" "usda UsdaProvider"; do
  read -r provider class <<<"$entry"
  mkdir "$work/$provider"
  javac -cp "$work/core.jar:$kotlin_stdlib" -d "$work/$provider" \
    "maven-providers/$class.java"
  jar --create --file "$work/$provider.jar" -C "$work/$provider" .
  "${maven[@]}" org.apache.maven.plugins:maven-install-plugin:3.1.4:install-file \
    "-Dfile=$work/$provider.jar" "-DpomFile=$root/maven-providers/$provider.xml"
done
"${maven[@]}" -f "$root/maven-consumer.xml" \
  org.apache.maven.plugins:maven-dependency-plugin:3.9.0:copy-dependencies \
  "-DoutputDirectory=$work/consumer-deps"
classpath="$(IFS=:; jars=("$work"/consumer-deps/*.jar); printf '%s' "${jars[*]}")"
kotlinc -cp "$classpath" Consumer.kt -d "$work/consumer.jar"
javac -cp "$work/consumer.jar:$classpath" -d "$work" JavaConsumer.java MavenProvidersConsumer.java
PATH="$work" "$java" -cp "$work/consumer.jar:$classpath" poc.ConsumerKt
PATH="$work" "$java" -cp "$work:$work/consumer.jar:$classpath" poc.JavaConsumer
PATH="$work" "$java" -cp "$work:$work/consumer.jar:$classpath" poc.MavenProvidersConsumer
