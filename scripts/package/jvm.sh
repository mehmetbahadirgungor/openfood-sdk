#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
if [[ $# != 1 ]]; then
    printf 'Usage: %s <new-output-directory>\n' "$0" >&2
    exit 2
fi
mkdir -- "$1"
output=$(cd -- "$1" && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
: "${JNA_JAR:?Set JNA_JAR to the absolute path of the JNA jar}"
: "${COROUTINES_JAR:?Set COROUTINES_JAR to the absolute path of the coroutines jar}"
: "${SERIALIZATION_JSON_JAR:?Set SERIALIZATION_JSON_JAR to the absolute path of the Kotlin JSON runtime jar}"
: "${SERIALIZATION_CORE_JAR:?Set SERIALIZATION_CORE_JAR to the absolute path of the Kotlin serialization runtime jar}"
: "${SERIALIZATION_PLUGIN:?Set SERIALIZATION_PLUGIN to the absolute path of the Kotlin serialization compiler plugin}"
kotlinc=${KOTLINC:-kotlinc}
jar=${JAR:-jar}
separator=:
case "$(uname -s)" in
    Linux) os=linux; prefix=lib; suffix=so ;;
    Darwin) os=darwin; prefix=lib; suffix=dylib ;;
    MINGW*|MSYS*|CYGWIN*) os=win32; prefix=; suffix=dll; separator=';' ;;
    *) printf '%s\n' 'Unsupported JVM packaging host.' >&2; exit 1 ;;
esac
case "$(uname -m)" in
    x86_64|amd64) arch=x86-64 ;;
    aarch64|arm64) arch=aarch64 ;;
    *) printf '%s\n' 'Unsupported JVM packaging architecture.' >&2; exit 1 ;;
esac
resource="$os-$arch"
version=0.1.0
runtime="$JNA_JAR$separator$COROUTINES_JAR$separator$SERIALIZATION_JSON_JAR$separator$SERIALIZATION_CORE_JAR"

cargo build --locked --release -p openfood-uniffi -p openfood-off-native -p openfood-usda-native
cargo build --locked -p openfood-uniffi --features bindgen --bin openfood-bindgen
target=$(cd -- "${CARGO_TARGET_DIR:-target}" && pwd)
generated="$work/generated"
"$target/debug/openfood-bindgen" generate "$target/release/${prefix}openfood_uniffi.$suffix" \
    --language kotlin --out-dir "$generated" --no-format

write_pom() {
    local name=$1 description=$2 core=$3
    local artifact="${name}-jvm"
    local pom="$output/$artifact-$version.pom"
    cat > "$pom" <<POM
<project xmlns="http://maven.apache.org/POM/4.0.0" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
  xsi:schemaLocation="http://maven.apache.org/POM/4.0.0 https://maven.apache.org/xsd/maven-4.0.0.xsd">
  <modelVersion>4.0.0</modelVersion>
  <groupId>org.openfood</groupId>
  <artifactId>$artifact</artifactId>
  <version>$version</version>
  <packaging>jar</packaging>
  <name>$description</name>
  <licenses>
    <license><name>MIT</name><url>https://opensource.org/license/mit</url></license>
    <license><name>Apache-2.0</name><url>https://www.apache.org/licenses/LICENSE-2.0</url></license>
  </licenses>
  <dependencies>
POM
    if [[ $core == yes ]]; then
        cat >> "$pom" <<'POM'
    <dependency><groupId>org.jetbrains.kotlin</groupId><artifactId>kotlin-stdlib</artifactId><version>2.2.21</version></dependency>
    <dependency><groupId>org.jetbrains.kotlinx</groupId><artifactId>kotlinx-coroutines-core-jvm</artifactId><version>1.8.0</version></dependency>
    <dependency><groupId>org.jetbrains.kotlinx</groupId><artifactId>kotlinx-serialization-json-jvm</artifactId><version>1.9.0</version></dependency>
    <dependency><groupId>net.java.dev.jna</groupId><artifactId>jna</artifactId><version>5.17.0</version></dependency>
POM
    else
        cat >> "$pom" <<POM
    <dependency><groupId>org.openfood</groupId><artifactId>openfood-jvm</artifactId><version>$version</version></dependency>
POM
    fi
    printf '  </dependencies>\n</project>\n' >> "$pom"
}

pack() {
    local name=$1 rust_library=$2 description=$3
    local destination="$work/$name" core=no
    local artifact="$output/$name-jvm-$version.jar"
    local sources=("$root/packages/jvm/$name/src/main/kotlin")
    local compiler_classpath=$runtime
    mkdir -p "$destination/classes"
    if [[ $name == openfood ]]; then
        core=yes
        sources+=("$generated")
    else
        compiler_classpath+="$separator$output/openfood-jvm-$version.jar"
    fi
    "$kotlinc" "${sources[@]}" -jvm-target 17 -Werror -classpath "$compiler_classpath" \
        -Xplugin="$SERIALIZATION_PLUGIN" -d "$destination/classes"
    mkdir -p "$destination/classes/$resource" "$destination/classes/META-INF"
    cp -- "$target/release/${prefix}${rust_library}.$suffix" "$destination/classes/$resource/"
    cp -- LICENSE-MIT LICENSE-APACHE "$destination/classes/META-INF/"
    "$jar" --create --file "$artifact" -C "$destination/classes" .
    write_pom "$name" "$description" "$core"
    printf '%s\n' "$artifact"
}

pack openfood openfood_uniffi 'OpenFood SDK for Kotlin and Java'
pack openfood-off openfood_off_native 'Open Food Facts for the OpenFood JVM SDK'
pack openfood-usda openfood_usda_native 'USDA FoodData Central for the OpenFood JVM SDK'
