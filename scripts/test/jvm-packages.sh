#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
source scripts/package/native-platform.sh
source scripts/test/m12-zip.sh
openfood_native_platform
kotlinc=$(command -v -- "${KOTLINC:-kotlinc}")
java=$(command -v -- "${JAVA:-java}")
javac=$(command -v -- "${JAVAC:-javac}")
mvn=${MAVEN:-mvn}
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
if [[ $# == 1 ]]; then
    archives=$(cd -- "$1" && pwd)
else
    archives="$work/dist"
    bash scripts/package/jvm.sh "$archives"
fi

version=0.1.0
repository="$work/repository"
install_plugin=org.apache.maven.plugins:maven-install-plugin:3.1.4:install-file
dependency_plugin=org.apache.maven.plugins:maven-dependency-plugin:3.9.0:build-classpath
for artifact in openfood-jvm openfood-off-jvm openfood-usda-jvm; do
    archive="$archives/$artifact-$version.jar"
    sources_archive="$archives/$artifact-$version-sources.jar"
    javadoc_archive="$archives/$artifact-$version-javadoc.jar"
    package=${artifact%-jvm}
    for candidate in "$archive" "$sources_archive" "$javadoc_archive"; do
        m12_zip test "$candidate"
        entries=$(m12_zip list "$candidate")
        grep -Fxq "META-INF/$package/LICENSE-MIT" <<< "$entries"
        grep -Fxq "META-INF/$package/LICENSE-APACHE" <<< "$entries"
        grep -Fxq "META-INF/$package/THIRD_PARTY_NOTICES.txt" <<< "$entries"
    done
    "$mvn" -B -q -Dmaven.repo.local="$(openfood_native_path "$repository")" "$install_plugin" \
        -Dfile="$(openfood_native_path "$archive")" -DpomFile="$(openfood_native_path "$archives/$artifact-$version.pom")" \
        -Dsources="$(openfood_native_path "$sources_archive")" -Djavadoc="$(openfood_native_path "$javadoc_archive")"
done

java_bin=$(dirname -- "$(realpath -- "$java")")
separator=:
if [[ $native_os == win ]]; then
    separator=';'
    # Keep Git Bash utilities beside their MSYS runtime DLLs.
    consumer_path="/usr/bin:$java_bin"
else
    mkdir -p "$work/bin"
    for command in bash cat cut dirname env grep head readlink realpath sed tr uname xargs; do
        path=$(type -P -- "$command" || true)
        if [[ -n $path ]]; then ln -s -- "$path" "$work/bin/$command"; fi
    done
    consumer_path="$work/bin:$java_bin"
fi

consumer_classpath() {
    local mode=$1
    shift
    local directory="$work/$mode" artifact
    mkdir -p "$directory/classes"
    {
        printf '%s\n' '<project><modelVersion>4.0.0</modelVersion><groupId>fixture</groupId><artifactId>consumer</artifactId><version>0.1</version><dependencies>'
        for artifact in "$@"; do
            printf '<dependency><groupId>io.github.mehmetbahadirgungor</groupId><artifactId>%s</artifactId><version>%s</version></dependency>\n' "$artifact" "$version"
        done
        printf '%s\n' '</dependencies></project>'
    } > "$directory/pom.xml"
    # Resolve runtime dependencies once, then prove the same graph resolves offline.
    "$mvn" -B -q -Dmaven.repo.local="$(openfood_native_path "$repository")" -f "$directory/pom.xml" "$dependency_plugin" \
        -Dmdep.outputFile="$(openfood_native_path "$directory/resolved")"
    "$mvn" -o -B -q -Dmaven.repo.local="$(openfood_native_path "$repository")" -f "$directory/pom.xml" "$dependency_plugin" \
        -Dmdep.outputFile="$(openfood_native_path "$directory/classpath")"
}

run_installed() {
    local work_mode=$1 main=$2
    shift 2
    local directory="$work/$work_mode"
    local classpath
    classpath=$(cat "$directory/classpath")
    (
        cd -- "$directory"
        export PATH="$consumer_path"
        unset LD_LIBRARY_PATH DYLD_LIBRARY_PATH JNA_LIBRARY_PATH
        if command -v cargo >/dev/null || command -v rustc >/dev/null || command -v rustup >/dev/null; then
            printf '%s\n' 'Rust tooling must be absent from the Maven consumer PATH.' >&2
            exit 1
        fi
        "$java" -Djna.nosys=true -Djna.tmpdir="$(openfood_native_path "$directory")" \
            -cp "$(openfood_native_path "$directory/classes")$separator$classpath" "$main" "$@"
    )
}

consumer_classpath core openfood-jvm
core_classpath=$(cat "$work/core/classpath")
test_source="$root/packages/jvm/openfood/src/test"
PATH="$consumer_path" "$kotlinc" "$test_source/kotlin/org/openfood/sdk/ClientConsumer.kt" \
    -jvm-target 17 -Werror -classpath "$core_classpath" -d "$work/core/classes"
PATH="$consumer_path" "$javac" --release 17 -Werror -classpath "$core_classpath" \
    -d "$work/core/classes" "$test_source/java/ClientConsumer.java"
run_installed core org.openfood.sdk.ClientConsumerKt "$root/tests/fixtures/common/food.json"
run_installed core ClientConsumer

run_providers() {
    local mode=$1 main=$2
    shift 2
    local test="$root/packages/jvm/tests"
    local sources=("$test/ProviderInstall.java")
    local artifact
    for artifact in "$@"; do
        case "$artifact" in
            openfood-off-jvm) sources+=("$test/OffInstall.java") ;;
            openfood-usda-jvm) sources+=("$test/UsdaInstall.java") ;;
        esac
    done
    if [[ $mode == both ]]; then sources+=("$test/BothInstall.java"); fi
    consumer_classpath "$mode" "$@"
    PATH="$consumer_path" "$javac" --release 17 -Werror -classpath "$(cat "$work/$mode/classpath")" \
        -d "$work/$mode/classes" "${sources[@]}"
    run_installed "$mode" "$main"
}

run_providers off OffInstall openfood-off-jvm
run_providers usda UsdaInstall openfood-usda-jvm
run_providers both BothInstall openfood-off-jvm openfood-usda-jvm

# Use checked-in transport responses against the exact installed binaries.
if [[ ${OPENFOOD_SKIP_CARGO_LIBRARY_TEST:-0} != 1 ]]; then
    for provider in off usda; do
        archive="$archives/openfood-$provider-jvm-$version.jar"
        entry=$(m12_zip list "$archive" | grep -E "^${jna_resource}/(lib)?openfood_${provider}_native\.(so|dylib|dll)$")
        m12_zip extract-file "$archive" "$entry" "$work/${entry##*/}"
        case "$provider" in
            off) OPENFOOD_OFF_LIBRARY=$(openfood_native_path "$work/${entry##*/}"); export OPENFOOD_OFF_LIBRARY ;;
            usda) OPENFOOD_USDA_LIBRARY=$(openfood_native_path "$work/${entry##*/}"); export OPENFOOD_USDA_LIBRARY ;;
        esac
    done
    cargo test --locked -p openfood-provider-native --test libraries -- --ignored
fi
