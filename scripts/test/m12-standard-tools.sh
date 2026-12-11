#!/usr/bin/env bash
set -euo pipefail

: "${GITHUB_PATH:?Use this tool bootstrap on the selected standard GitHub runner.}"
: "${GITHUB_ENV:?Use this tool bootstrap on the selected standard GitHub runner.}"
: "${RUNNER_TEMP:?The selected runner must supply its temporary directory.}"
: "${RUSTUP_TOOLCHAIN:?Select the pinned release target toolchain.}"

source scripts/test/m12-tools.sh
source scripts/test/m12-dotnet.sh
m12_require_commands cargo rustup git curl jq openssl unzip tar gzip realpath readlink sha256sum \
    node npm python "${DOTNET:-dotnet}" "${JAVA:-java}" "${JAVAC:-javac}" "${JAR:-jar}" "${DART:-dart}"
case "$(uname -s)" in
    Linux) m12_require_commands cc /usr/bin/time ;;
    MINGW*|MSYS*|CYGWIN*) m12_require_commands cygpath powershell.exe ;;
esac
m12_verify_dotnet "${DOTNET:-dotnet}"

rustup toolchain install "$RUSTUP_TOOLCHAIN" --profile minimal --component rustfmt,clippy
rustup target add --toolchain "$RUSTUP_TOOLCHAIN" wasm32-unknown-unknown
cargo install --locked --version 0.2.130 wasm-bindgen-cli --bin wasm-bindgen

source scripts/package/native-platform.sh
openfood_native_platform
if [[ $native_os == win ]]; then
    JAVA_HOME=$(openfood_native_path "${JAVA_HOME:?Set the selected JDK directory}")
    export JAVA_HOME
    probe=$(mktemp -d)
    trap 'rm -rf -- "$probe"' EXIT
    printf 'fn main() {}\n' | rustc --crate-name openfood_linker_probe - -o "$probe/linker-probe.exe"
    "$probe/linker-probe.exe"
fi
base="$RUNNER_TEMP/openfood-m12-tools"
if [[ $native_os == win ]]; then base=$("$host_cygpath" -u -- "$base"); fi
mkdir -p "$base"
npm install --prefix "$base/npm" --no-save --no-fund --no-audit typescript@5.9.3
printf 'TSC=%s\n' "$base/npm/node_modules/.bin/tsc" >> "$GITHUB_ENV"

python -m pip install --disable-pip-version-check maturin==1.10.2 setuptools==80.9.0 wheel==0.45.1
host_python=${HOST_PYTHON:-python}
if [[ $native_os == win && $host_python == [A-Za-z]:* ]]; then
    host_python=$("$host_cygpath" -u -- "$host_python")
fi
"$host_python" -m pip install --disable-pip-version-check PyYAML==6.0.3
if [[ $native_os == linux ]]; then python -m pip install --disable-pip-version-check auditwheel patchelf; fi

download() {
    curl --proto '=https' --tlsv1.2 --fail --silent --show-error --location "$1" -o "$2"
}

central=https://repo.maven.apache.org/maven2
download https://github.com/JetBrains/kotlin/releases/download/v2.2.21/kotlin-compiler-2.2.21.zip "$base/kotlin.zip"
unzip -q "$base/kotlin.zip" -d "$base"
download "$central/org/apache/maven/apache-maven/3.9.12/apache-maven-3.9.12-bin.tar.gz" "$base/maven.tar.gz"
tar -xzf "$base/maven.tar.gz" -C "$base"
download "$central/net/java/dev/jna/jna/5.17.0/jna-5.17.0.jar" "$base/jna.jar"
download "$central/org/jetbrains/kotlinx/kotlinx-coroutines-core-jvm/1.8.0/kotlinx-coroutines-core-jvm-1.8.0.jar" "$base/coroutines.jar"
for library in json core; do
    file="kotlinx-serialization-$library-jvm-1.9.0.jar"
    download "$central/org/jetbrains/kotlinx/kotlinx-serialization-$library-jvm/1.9.0/$file" "$base/$file"
done

m12_require_commands "${MATURIN:-maturin}" "${WASM_BINDGEN:-wasm-bindgen}" \
    "$base/npm/node_modules/.bin/tsc" "$base/kotlinc/bin/kotlinc" "$base/apache-maven-3.9.12/bin/mvn" "$host_python"
if [[ $native_os == linux ]]; then m12_require_commands "${AUDITWHEEL:-auditwheel}" patchelf; fi
python -c 'import ensurepip, venv, wheel'
"$host_python" -c 'import yaml'
"$base/npm/node_modules/.bin/tsc" --version
"$base/kotlinc/bin/kotlinc" -version
"$base/apache-maven-3.9.12/bin/mvn" --version
printf '%s\n' 'M12 native validation tools are available.'

printf '%s\n' "$(openfood_native_path "$base/apache-maven-3.9.12/bin")" >> "$GITHUB_PATH"
{
    if [[ $native_os == win ]]; then printf 'JAVA_HOME=%s\n' "$JAVA_HOME"; fi
    printf 'KOTLINC=%s\n' "$base/kotlinc/bin/kotlinc"
    printf 'KOTLIN_STDLIB=%s\n' "$base/kotlinc/lib/kotlin-stdlib.jar"
    printf 'JNA_JAR=%s\n' "$base/jna.jar"
    printf 'COROUTINES_JAR=%s\n' "$base/coroutines.jar"
    printf 'SERIALIZATION_JSON_JAR=%s\n' "$base/kotlinx-serialization-json-jvm-1.9.0.jar"
    printf 'SERIALIZATION_CORE_JAR=%s\n' "$base/kotlinx-serialization-core-jvm-1.9.0.jar"
    printf 'SERIALIZATION_PLUGIN=%s\n' "$base/kotlinc/lib/kotlinx-serialization-compiler-plugin.jar"
} >> "$GITHUB_ENV"
