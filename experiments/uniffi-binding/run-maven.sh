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
separator=:
prefix=lib
machine="$(uname -m)"
if [[ "${RUNNER_OS:-}" == Windows && "${RUNNER_ARCH:-}" == ARM64 ]]; then
  machine=aarch64
fi
case "$(uname -s):$machine" in
  Linux:x86_64) platform=linux-x86-64; extension=so ;;
  Linux:aarch64|Linux:arm64) platform=linux-aarch64; extension=so ;;
  Darwin:x86_64) platform=darwin-x86-64; extension=dylib ;;
  Darwin:arm64) platform=darwin-aarch64; extension=dylib ;;
  MINGW*:x86_64|MSYS*:x86_64|CYGWIN*:x86_64)
    platform=win32-x86-64; extension=dll; prefix=; separator=';' ;;
  MINGW*:aarch64|MSYS*:aarch64|CYGWIN*:aarch64)
    platform=win32-aarch64; extension=dll; prefix=; separator=';' ;;
  *) echo "Unsupported Maven fixture host: $(uname -sm)" >&2; exit 2 ;;
esac
native_path() {
  if [[ "$separator" == ';' ]]; then
    cygpath -m "$1"
  else
    printf '%s' "$1"
  fi
}

classpath_of() {
  local entry joined=
  for entry in "$@"; do
    joined="${joined:+$joined$separator}$(native_path "$entry")"
  done
  printf '%s' "$joined"
}

artifact="uniffi-$platform"
library="$work/target/debug/${prefix}openfood_poc_uniffi.$extension"
for pom in maven-core.xml maven-consumer.xml maven-providers/off.xml maven-providers/usda.xml; do
  sed "s/uniffi-linux-x64/$artifact/g" "$pom" >"$work/$(basename "$pom")"
done
"$work/target/debug/generate" generate --library "$library" --language kotlin \
  --out-dir "$work/generated" --no-format
bindings="$work/generated/uniffi/openfood_poc_uniffi/openfood_poc_uniffi.kt"
kotlinc -cp "$(classpath_of "$JNA_JAR" "$COROUTINES_JAR")" "$bindings" CallbackHandles.kt -d "$work/core.jar"
mkdir "$work/$platform"
cp "$library" "$work/$platform/"
jar --update --file "$work/core.jar" -C "$work" "$platform"
maven=(mvn -B -ntp "-Dmaven.repo.local=$(native_path "$work/repository")")
"${maven[@]}" org.apache.maven.plugins:maven-install-plugin:3.1.4:install-file \
  "-Dfile=$(native_path "$work/core.jar")" "-DpomFile=$(native_path "$work/maven-core.xml")"
kotlin_stdlib="$(dirname "$(command -v kotlinc)")/../lib/kotlin-stdlib.jar"
for entry in "off OffProvider" "usda UsdaProvider"; do
  read -r provider class <<<"$entry"
  mkdir "$work/$provider"
  javac -cp "$(classpath_of "$work/core.jar" "$kotlin_stdlib")" -d "$work/$provider" \
    "maven-providers/$class.java"
  jar --create --file "$work/$provider.jar" -C "$work/$provider" .
  "${maven[@]}" org.apache.maven.plugins:maven-install-plugin:3.1.4:install-file \
    "-Dfile=$(native_path "$work/$provider.jar")" "-DpomFile=$(native_path "$work/$provider.xml")"
done
"${maven[@]}" -f "$work/maven-consumer.xml" \
  org.apache.maven.plugins:maven-dependency-plugin:3.9.0:copy-dependencies \
  "-DoutputDirectory=$(native_path "$work/consumer-deps")"
jars=("$work"/consumer-deps/*.jar)
classpath="$(classpath_of "${jars[@]}")"
kotlinc -cp "$classpath" Consumer.kt MavenKotlinProvidersConsumer.kt -d "$work/consumer.jar"
javac -cp "$(classpath_of "$work/consumer.jar" "${jars[@]}")" -d "$work" JavaConsumer.java MavenProvidersConsumer.java
PATH="$work" "$java" -cp "$(classpath_of "$work/consumer.jar" "${jars[@]}")" poc.ConsumerKt
PATH="$work" "$java" -cp "$(classpath_of "$work" "$work/consumer.jar" "${jars[@]}")" poc.JavaConsumer
PATH="$work" "$java" -cp "$(classpath_of "$work" "$work/consumer.jar" "${jars[@]}")" poc.MavenProvidersConsumer
PATH="$work" "$java" -cp "$(classpath_of "$work/consumer.jar" "${jars[@]}")" poc.MavenKotlinProvidersConsumerKt
