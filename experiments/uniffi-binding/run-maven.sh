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
case "$(uname -s):$(uname -m)" in
  Linux:x86_64) platform=linux-x86-64; extension=so ;;
  Linux:aarch64|Linux:arm64) platform=linux-aarch64; extension=so ;;
  Darwin:x86_64) platform=darwin-x86-64; extension=dylib ;;
  Darwin:arm64) platform=darwin-aarch64; extension=dylib ;;
  *) echo "Unsupported Maven fixture host: $(uname -sm)" >&2; exit 2 ;;
esac
artifact="uniffi-$platform"
library="$work/target/debug/libopenfood_poc_uniffi.$extension"
for pom in maven-core.xml maven-consumer.xml maven-providers/off.xml maven-providers/usda.xml; do
  sed "s/uniffi-linux-x64/$artifact/g" "$pom" >"$work/$(basename "$pom")"
done
"$work/target/debug/generate" generate --library "$library" --language kotlin \
  --out-dir "$work/generated" --no-format
bindings="$work/generated/uniffi/openfood_poc_uniffi/openfood_poc_uniffi.kt"
kotlinc -cp "$JNA_JAR:$COROUTINES_JAR" "$bindings" -d "$work/core.jar"
mkdir "$work/$platform"
cp "$library" "$work/$platform/"
jar --update --file "$work/core.jar" -C "$work" "$platform"
maven=(mvn -B -ntp "-Dmaven.repo.local=$work/repository")
"${maven[@]}" org.apache.maven.plugins:maven-install-plugin:3.1.4:install-file \
  "-Dfile=$work/core.jar" "-DpomFile=$work/maven-core.xml"
kotlin_stdlib="$(dirname "$(command -v kotlinc)")/../lib/kotlin-stdlib.jar"
for entry in "off OffProvider" "usda UsdaProvider"; do
  read -r provider class <<<"$entry"
  mkdir "$work/$provider"
  javac -cp "$work/core.jar:$kotlin_stdlib" -d "$work/$provider" \
    "maven-providers/$class.java"
  jar --create --file "$work/$provider.jar" -C "$work/$provider" .
  "${maven[@]}" org.apache.maven.plugins:maven-install-plugin:3.1.4:install-file \
    "-Dfile=$work/$provider.jar" "-DpomFile=$work/$provider.xml"
done
"${maven[@]}" -f "$work/maven-consumer.xml" \
  org.apache.maven.plugins:maven-dependency-plugin:3.9.0:copy-dependencies \
  "-DoutputDirectory=$work/consumer-deps"
classpath="$(IFS=:; jars=("$work"/consumer-deps/*.jar); printf '%s' "${jars[*]}")"
kotlinc -cp "$classpath" Consumer.kt MavenKotlinProvidersConsumer.kt -d "$work/consumer.jar"
javac -cp "$work/consumer.jar:$classpath" -d "$work" JavaConsumer.java MavenProvidersConsumer.java
PATH="$work" "$java" -cp "$work/consumer.jar:$classpath" poc.ConsumerKt
PATH="$work" "$java" -cp "$work:$work/consumer.jar:$classpath" poc.JavaConsumer
PATH="$work" "$java" -cp "$work:$work/consumer.jar:$classpath" poc.MavenProvidersConsumer
PATH="$work" "$java" -cp "$work/consumer.jar:$classpath" poc.MavenKotlinProvidersConsumerKt
