#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
source scripts/package/new-output-directory.sh
source scripts/test/m12-tools.sh
if [[ $# != 1 || $(uname -s) != Darwin ]]; then
    printf '%s\n' 'This runner requires an authorized manual macOS build.' >&2
    exit 2
fi
batch=$1
case "$batch" in desktop|simulator|safari) ;; *) exit 2 ;; esac
m12_require_commands git curl tar python3 xcodebuild xcrun sw_vers
case "$batch" in
    desktop) m12_require_commands brew node npm openssl unzip gzip readlink realpath shasum codesign ;;
    simulator) m12_require_commands flutter ;;
    safari) m12_require_commands node npm unzip sudo /usr/bin/safaridriver ;;
esac
arch=$(uname -m)
if [[ $arch == arm64 && -n ${CM_COMMIT:-} ]]; then
    channel=Codemagic
    revision=$CM_COMMIT
    dart_arch=arm64
elif [[ $arch == x86_64 && $batch == desktop && ${GITHUB_ACTIONS:-} == true && ${RUNNER_ARCH:-} == X64 ]]; then
    channel=GitHub-Actions
    revision=${OPENFOOD_VALIDATION_REVISION:-${GITHUB_SHA:?GitHub checkout SHA is required}}
    dart_arch=x64
else
    printf '%s\n' 'Use Apple Silicon on Codemagic or native Intel on GitHub Actions.' >&2
    exit 2
fi
test "$(git rev-parse HEAD)" = "$revision"
test -z "$(git status --porcelain)"
candidate=77a7600cec7d1f25d44202164699ccc48d418bbe
if [[ $(git rev-parse --is-shallow-repository) == true ]]; then
    git fetch --no-tags --unshallow origin
fi
git merge-base --is-ancestor "$candidate" "$revision"

stage="$root/target/m12-evidence/$batch"
openfood_new_output_directory "$stage"
tools=$(mktemp -d)
trap 'rm -rf -- "$tools"' EXIT
export PATH="${CARGO_HOME:-$HOME/.cargo}/bin:$PATH"
if ! command -v rustup >/dev/null; then
    curl --proto '=https' --tlsv1.2 --fail --silent --show-error --location https://sh.rustup.rs \
        | sh -s -- -y --no-modify-path --default-toolchain none
fi
rustup toolchain install 1.96.0 --profile minimal --component clippy,rustfmt
sw_vers
xcodebuild -version
rustc --version

if [[ $batch == desktop || $batch == safari ]]; then
    node --version | grep -E '^v22\.'
    curl --proto '=https' --tlsv1.2 -fsSL \
        "https://storage.googleapis.com/dart-archive/channels/stable/release/3.10.0/sdk/dartsdk-macos-$dart_arch-release.zip" \
        -o "$tools/dart.zip"
    unzip -q "$tools/dart.zip" -d "$tools"
    export PATH="$tools/dart-sdk/bin:$PATH"
    export DART="$tools/dart-sdk/bin/dart"
    dart --version
    npm install --prefix "$tools/npm" --no-save --no-audit --no-fund typescript@5.9.3
    export TSC="$tools/npm/node_modules/.bin/tsc"
    rustup target add wasm32-unknown-unknown
    cargo install --locked --version 0.2.130 wasm-bindgen-cli --bin wasm-bindgen
    export WASM_BINDGEN
    WASM_BINDGEN=$(command -v wasm-bindgen)
fi

if [[ $batch == desktop ]]; then
    for formula in maven jq uv; do
        brew list --versions "$formula" >/dev/null || brew install "$formula"
    done
    uv python install 3.10
    "$(uv python find --managed-python 3.10)" -m venv "$tools/python"
    export PYTHON="$tools/python/bin/python" BUILD_PYTHON="$tools/python/bin/python" MATURIN="$tools/python/bin/maturin"
    "$PYTHON" -m pip install --disable-pip-version-check maturin==1.10.2 setuptools==80.9.0 wheel==0.45.1 PyYAML==6.0.3
    "$PYTHON" --version
    export HOST_PYTHON="$PYTHON" PYO3_PYTHON="$PYTHON"
    SWIFT_BIN=$(dirname -- "$(command -v swiftc)")
    export SWIFT_BIN
    rustup toolchain install 1.91.0 --profile minimal
    rustup target add aarch64-apple-darwin x86_64-apple-darwin aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios

    export JAVA_HOME
    JAVA_HOME=$(/usr/libexec/java_home -v 17)
    export JAVA="$JAVA_HOME/bin/java" JAVAC="$JAVA_HOME/bin/javac" JAR="$JAVA_HOME/bin/jar"
    export PATH="$JAVA_HOME/bin:$PATH"
    "$JAVA" -version
    curl --proto '=https' --tlsv1.2 -fsSL \
        https://github.com/JetBrains/kotlin/releases/download/v2.2.21/kotlin-compiler-2.2.21.zip \
        -o "$tools/kotlin.zip"
    unzip -q "$tools/kotlin.zip" -d "$tools"
    export KOTLINC="$tools/kotlinc/bin/kotlinc"
    export KOTLIN_STDLIB="$tools/kotlinc/lib/kotlin-stdlib.jar"
    export SERIALIZATION_PLUGIN="$tools/kotlinc/lib/kotlinx-serialization-compiler-plugin.jar"
    export JNA_JAR="$tools/jna-5.17.0.jar" COROUTINES_JAR="$tools/kotlinx-coroutines-core-jvm-1.8.0.jar"
    export SERIALIZATION_JSON_JAR="$tools/kotlinx-serialization-json-jvm-1.9.0.jar"
    export SERIALIZATION_CORE_JAR="$tools/kotlinx-serialization-core-jvm-1.9.0.jar"
    central=https://repo.maven.apache.org/maven2
    curl --proto '=https' --tlsv1.2 -fsSL "$central/net/java/dev/jna/jna/5.17.0/jna-5.17.0.jar" -o "$JNA_JAR"
    curl --proto '=https' --tlsv1.2 -fsSL "$central/org/jetbrains/kotlinx/kotlinx-coroutines-core-jvm/1.8.0/kotlinx-coroutines-core-jvm-1.8.0.jar" -o "$COROUTINES_JAR"
    for library in json core; do
        file="kotlinx-serialization-$library-jvm-1.9.0.jar"
        curl --proto '=https' --tlsv1.2 -fsSL "$central/org/jetbrains/kotlinx/kotlinx-serialization-$library-jvm/1.9.0/$file" -o "$tools/$file"
    done

    export DOTNET_ROOT="$tools/dotnet" DOTNET="$tools/dotnet/dotnet"
    case "$arch" in
        arm64) dotnet_arch=arm64; dotnet_hash=4930fde3d05c805ea811953d18fdad639dc5b06d865a24a5cbfa19552ec136b5cd30795d73c9cac5df4ec7e3f8c9236df154d2edb3ee3adbee0156f674cf4543 ;;
        x86_64) dotnet_arch=x64; dotnet_hash=7bfabbb3225bf94932bbc22e2bd736b4198c4411845de25e0f20c890acc018d3748932e243110a378d328e4fef46869e484d74078b180fbf596f5ded22db77e5 ;;
    esac
    dotnet_archive="$tools/dotnet-sdk-10.0.405-osx-$dotnet_arch.tar.gz"
    curl --proto '=https' --tlsv1.2 -fsSL \
        "https://builds.dotnet.microsoft.com/dotnet/Sdk/10.0.405/${dotnet_archive##*/}" -o "$dotnet_archive"
    printf '%s  %s\n' "$dotnet_hash" "$dotnet_archive" | shasum -a 512 -c
    mkdir -- "$DOTNET_ROOT"
    tar -xzf "$dotnet_archive" -C "$DOTNET_ROOT"
    "$DOTNET" --version
    m12_require_commands jq mvn "$MATURIN" "$KOTLINC" "$JAVA" "$JAVAC" "$JAR" "$DOTNET" "$SWIFT_BIN/swiftc"
    "$PYTHON" -c 'import ensurepip, venv, wheel, yaml'
fi

if [[ $batch == simulator ]]; then
    flutter --version
    flutter precache --ios
fi
if [[ $batch == safari ]]; then
    sudo -n /usr/bin/safaridriver --enable
fi

{
    sw_vers
    xcodebuild -version
    rustc --version
    if [[ $batch == simulator ]]; then
        flutter --version
    else
        node --version
        dart --version
        "$WASM_BINDGEN" --version
    fi
    if [[ $batch == desktop ]]; then
        "$PYTHON" --version
        "$JAVA" -version 2>&1
        "$DOTNET" --version
    fi
} > "$stage/toolchains.txt"
bash scripts/test/m12-apple.sh "$batch" "$stage" 2>&1 | tee "$stage/validation.log"
xcode=$(xcodebuild -version | sed -n '1p')
python3 scripts/test/m12-evidence.py record --stage "$stage" --candidate "$candidate" --revision "$revision" \
    --channel "$channel" --target "apple-$batch-$arch" --toolchain "$xcode" --toolchain 'Rust 1.96.0'
