#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
source scripts/package/new-output-directory.sh
source scripts/test/m12-tools.sh
source scripts/test/m12-dotnet.sh
if [[ ( $# != 1 && !( $# == 2 && $2 == --stage-only ) ) || $(uname -s) != Darwin ]]; then
    printf '%s\n' 'This runner requires an authorized manual macOS build (usage: m12-apple-runner.sh <batch> [--stage-only]).' >&2
    exit 2
fi
batch=$1
stage_only=0
if [[ ${2:-} == --stage-only ]]; then
    stage_only=1
fi
case "$batch" in desktop|desktop-continuation|swift-ios|simulator|safari) ;; *) exit 2 ;; esac
m12_require_commands git curl tar python3 xcodebuild xcrun swiftc sw_vers shasum
case "$batch" in
    desktop|desktop-continuation) m12_require_commands brew node npm openssl unzip gzip readlink realpath codesign lipo ;;
    swift-ios) m12_require_commands codesign lipo ;;
    simulator) m12_require_commands flutter ;;
    safari) m12_require_commands node npm unzip sudo /usr/bin/safaridriver ;;
esac
arch=$(uname -m)
if [[ $(sysctl -in sysctl.proc_translated 2>/dev/null || printf '0') == 1 ]]; then
    printf '%s\n' 'Translated Rosetta execution cannot satisfy native macOS validation.' >&2
    exit 2
fi
if [[ $arch == arm64 && -n ${CM_COMMIT:-} ]]; then
    channel=Codemagic
    revision=$CM_COMMIT
    dart_arch=arm64
    rust_arch=aarch64
    jna_arch=aarch64
    wasm_bindgen_release=wasm-bindgen-0.2.130-aarch64-apple-darwin
    wasm_bindgen_sha=b90ddb9357f584b1af897d58ad77e4cce2b48fc17e2a967bc249a87f72809444
    export OPENFOOD_APPLE_SWIFT_IOS="${OPENFOOD_APPLE_SWIFT_IOS:-1}"
elif [[ $arch == arm64 && ${GITHUB_ACTIONS:-} == true && ${RUNNER_ARCH:-} == ARM64 ]]; then
    channel=GitHub-Actions
    revision=${OPENFOOD_VALIDATION_REVISION:-${GITHUB_SHA:?GitHub checkout SHA is required}}
    dart_arch=arm64
    rust_arch=aarch64
    jna_arch=aarch64
    wasm_bindgen_release=wasm-bindgen-0.2.130-aarch64-apple-darwin
    wasm_bindgen_sha=b90ddb9357f584b1af897d58ad77e4cce2b48fc17e2a967bc249a87f72809444
    export CARGO_PROFILE_DEV_DEBUG=0 CARGO_PROFILE_TEST_DEBUG=0
    export OPENFOOD_APPLE_SWIFT_IOS="${OPENFOOD_APPLE_SWIFT_IOS:-1}"
elif [[ $arch == x86_64 && ( $batch == desktop || $batch == desktop-continuation || $batch == swift-ios ) && ${GITHUB_ACTIONS:-} == true && ${RUNNER_ARCH:-} == X64 ]]; then
    channel=GitHub-Actions
    revision=${OPENFOOD_VALIDATION_REVISION:-${GITHUB_SHA:?GitHub checkout SHA is required}}
    dart_arch=x64
    rust_arch=x86_64
    jna_arch=x86-64
    wasm_bindgen_release=wasm-bindgen-0.2.130-x86_64-apple-darwin
    wasm_bindgen_sha=eb209c115b7cb95832423c1aa3f4d06d6c53f63ef74fc4b6fb79ef0b2eea5f10
    # Keep debug outputs within the standard macos-15-intel runner disk allowance.
    export CARGO_PROFILE_DEV_DEBUG=0 CARGO_PROFILE_TEST_DEBUG=0
    # Intel macOS desktop validation is explicitly decoupled from iOS simulator execution.
    if [[ $batch == desktop ]]; then
        export OPENFOOD_APPLE_SWIFT_IOS="${OPENFOOD_APPLE_SWIFT_IOS:-0}"
    fi
else
    printf '%s\n' 'Use Apple Silicon on Codemagic or native Intel on GitHub Actions.' >&2
    exit 2
fi
test "$(git rev-parse HEAD)" = "$revision"
test -z "$(git status --porcelain)"
candidate=b75a98ca416cdd6f2a08734ccca20b966de5b7c2
if [[ $(git rev-parse --is-shallow-repository) == true ]]; then
    git fetch --no-tags --unshallow origin
fi
git merge-base --is-ancestor "$candidate" "$revision"
if ! git diff --quiet "$candidate" HEAD -- Cargo.toml Cargo.lock rust-toolchain.toml \
    LICENSE-MIT LICENSE-APACHE THIRD_PARTY_NOTICES.txt crates bindings \
    packages ':(exclude,glob)packages/**/tests/**'; then
    printf '%s\n' 'The SDK sources, dependency lock or licenses differ from the accepted candidate.' >&2
    exit 1
fi

stage="$root/target/m12-evidence/$batch"
openfood_new_output_directory "$stage"
if [[ $batch == desktop || $batch == desktop-continuation || $batch == swift-ios ]]; then
    mkdir -p "$stage/logs"
fi
tools=$(mktemp -d)
diag_root="$root/target/m12-diagnostics"
safari_diag_dir="$diag_root/safari"
cleanup_runner() {
    local rc=$?
    if [[ $rc -ne 0 && $channel == Codemagic ]]; then
        local diag_bundle="m12-diagnostics-$batch-$arch-$revision.tar.gz"
        if [[ $batch == safari ]]; then
            mkdir -p "$safari_diag_dir"
            if [[ -f $stage/toolchains.txt ]]; then
                cp -- "$stage/toolchains.txt" "$safari_diag_dir/toolchains.txt" || true
            fi
            if [[ -f $stage/validation.log ]]; then
                tail -c 65536 "$stage/validation.log" > "$safari_diag_dir/validation.log" || true
            fi
            "${PYTHON:-python3}" - "$safari_diag_dir" "$revision" "$batch" "$arch" <<'PY' || true
import hashlib
import json
from pathlib import Path
import sys

diag_dir = Path(sys.argv[1])
revision, batch, arch = sys.argv[2], sys.argv[3], sys.argv[4]
files = sorted(
    p for p in diag_dir.iterdir()
    if p.is_file() and not p.is_symlink() and p.name not in ("M12-DIAGNOSTICS.json", "M12-DIAGNOSTIC-SHA256SUMS")
)
meta = diag_dir / "M12-DIAGNOSTICS.json"
meta.write_text(json.dumps({
    "classification": "failed-run diagnostics only",
    "channel": "Codemagic",
    "target": f"apple-{batch}-{arch}",
    "validation_revision": revision,
    "logs": [p.name for p in files],
}, indent=2) + "\n", encoding="utf-8")
all_files = sorted([*files, meta], key=lambda p: p.name)
sums = diag_dir / "M12-DIAGNOSTIC-SHA256SUMS"
sums.write_text(
    "".join(f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}\n" for p in all_files),
    encoding="utf-8",
)
PY
            COPYFILE_DISABLE=1 tar -czf "$diag_root/$diag_bundle" -C "$diag_root" "$batch" || true
            (cd -- "$diag_root" && shasum -a 256 "$diag_bundle" > "$diag_bundle.sha256" && shasum -a 256 -c "$diag_bundle.sha256") || true
        else
            local batch_diag_dir="$diag_root/$batch"
            rm -rf -- "$batch_diag_dir"
            SUITE="$batch" "${PYTHON:-python3}" scripts/test/m12-diagnostics.py "$root/target/m12-evidence" "$batch_diag_dir" || true
            if [[ -d $batch_diag_dir ]]; then
                COPYFILE_DISABLE=1 tar -czf "$diag_root/$diag_bundle" -C "$diag_root" "$batch" || true
                (cd -- "$diag_root" && shasum -a 256 "$diag_bundle" > "$diag_bundle.sha256" && shasum -a 256 -c "$diag_bundle.sha256") || true
            fi
        fi
    fi
    # Ephemeral CI VMs are destroyed after the job; skip recursive temp deletion on success
    # so a completed validation cannot time out during post-run cleanup.
    if [[ ( ${GITHUB_ACTIONS:-} != true && -z ${CM_COMMIT:-} ) || ${OPENFOOD_APPLE_CLEAN_TOOLS:-0} == 1 || $rc -ne 0 ]]; then
        rm -rf -- "$tools"
    fi
    return "$rc"
}
trap cleanup_runner EXIT
export PATH="${CARGO_HOME:-$HOME/.cargo}/bin:$PATH"
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1
export RUSTUP_TOOLCHAIN=1.96.0
sw_vers
xcodebuild -version
df -h "$root" "${RUNNER_TEMP:-/tmp}" || true

if [[ $batch == safari ]]; then
    mkdir -p "$safari_diag_dir"
    export OPENFOOD_SAFARI_DIAGNOSTICS_DIR="$safari_diag_dir"
    bash scripts/test/m12-safari-preflight.sh "$safari_diag_dir"
    export OPENFOOD_SAFARI_PREFLIGHT_DONE=1
fi

if ! command -v rustup >/dev/null; then
    curl --proto '=https' --tlsv1.2 --fail --silent --show-error --location https://sh.rustup.rs \
        | sh -s -- -y --no-modify-path --default-toolchain none
fi
rustup toolchain install 1.96.0 --profile minimal --component clippy,rustfmt
rustc --version

if [[ $batch == desktop || $batch == desktop-continuation || $batch == safari ]]; then
    node --version | grep -E '^v22\.'
    [[ $(node -e 'process.stdout.write(`${process.platform}-${process.arch}`)') == "darwin-$dart_arch" ]]
    curl --proto '=https' --tlsv1.2 -fsSL \
        "https://storage.googleapis.com/dart-archive/channels/stable/release/3.10.0/sdk/dartsdk-macos-$dart_arch-release.zip" \
        -o "$tools/dart.zip"
    unzip -q "$tools/dart.zip" -d "$tools"
    rm -- "$tools/dart.zip"
    export PATH="$tools/dart-sdk/bin:$PATH"
    export DART="$tools/dart-sdk/bin/dart"
    dart_version=$("$DART" --version 2>&1)
    printf '%s\n' "$dart_version"
    grep -Fq "on \"macos_$dart_arch\"" <<< "$dart_version"
    npm install --prefix "$tools/npm" --no-save --no-audit --no-fund typescript@5.9.3
    export TSC="$tools/npm/node_modules/.bin/tsc"
    rustup target add wasm32-unknown-unknown
    curl --proto '=https' --tlsv1.2 -fsSL \
        "https://github.com/wasm-bindgen/wasm-bindgen/releases/download/0.2.130/$wasm_bindgen_release.tar.gz" \
        -o "$tools/$wasm_bindgen_release.tar.gz"
    (cd -- "$tools" && printf '%s  %s.tar.gz\n' "$wasm_bindgen_sha" "$wasm_bindgen_release" | shasum -a 256 -c)
    tar -xzf "$tools/$wasm_bindgen_release.tar.gz" -C "$tools" "$wasm_bindgen_release/wasm-bindgen"
    rm -- "$tools/$wasm_bindgen_release.tar.gz"
    export WASM_BINDGEN="$tools/$wasm_bindgen_release/wasm-bindgen"
    [[ $("$WASM_BINDGEN" --version | tr -d '\r') == 'wasm-bindgen 0.2.130' ]]
fi

if [[ $batch == desktop || $batch == desktop-continuation ]]; then
    [[ $(rustc --print host-tuple) == "$rust_arch-apple-darwin" ]]
    if ! command -v mvn >/dev/null; then
        brew install maven
    fi
    if ! command -v jq >/dev/null; then
        brew install jq
    fi
    if python3 -c 'import platform, sys; raise SystemExit(0 if sys.version_info[:2] == (3, 10) and platform.machine() == sys.argv[1] else 1)' "$arch" 2>/dev/null; then
        python3 -m venv "$tools/python"
    else
        brew list --versions uv >/dev/null || brew install uv
        uv python install 3.10
        "$(uv python find --managed-python 3.10)" -m venv "$tools/python"
    fi
    export PYTHON="$tools/python/bin/python" BUILD_PYTHON="$tools/python/bin/python" MATURIN="$tools/python/bin/maturin"
    "$PYTHON" -m pip install --disable-pip-version-check maturin==1.10.2 setuptools==80.9.0 wheel==0.45.1 PyYAML==6.0.3
    "$PYTHON" --version
    "$PYTHON" - "$arch" <<'PY'
import platform
import sys

if sys.version_info[:2] != (3, 10) or platform.machine() != sys.argv[1]:
    raise SystemExit(f"Unexpected Python runtime: {platform.python_version()} on {platform.machine()}")
PY
    export HOST_PYTHON="$PYTHON" PYO3_PYTHON="$PYTHON"
    SWIFT_BIN=$(dirname -- "$(command -v swiftc)")
    export SWIFT_BIN
    if [[ $batch == desktop ]]; then
        rustup toolchain install 1.91.0 --profile minimal
        rustup target add aarch64-apple-darwin x86_64-apple-darwin aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
    fi

    if [[ $arch == x86_64 && -n ${JAVA_HOME_17_X64:-} && -x $JAVA_HOME_17_X64/bin/java ]]; then
        export JAVA_HOME="$JAVA_HOME_17_X64"
    elif [[ $arch == arm64 && -n ${JAVA_HOME_17_ARM64:-} && -x $JAVA_HOME_17_ARM64/bin/java ]]; then
        export JAVA_HOME="$JAVA_HOME_17_ARM64"
    else
        export JAVA_HOME
        JAVA_HOME=$(/usr/libexec/java_home -v 17)
    fi
    export JAVA="$JAVA_HOME/bin/java" JAVAC="$JAVA_HOME/bin/javac" JAR="$JAVA_HOME/bin/jar"
    export PATH="$JAVA_HOME/bin:$PATH"
    java_properties=$("$JAVA" -XshowSettings:properties -version 2>&1)
    "$JAVA" -version
    grep -Eq "os.arch = $(if [[ $arch == arm64 ]]; then printf '%s' '(aarch64|arm64)'; else printf '%s' '(amd64|x86_64)'; fi)" <<< "$java_properties"
    curl --proto '=https' --tlsv1.2 -fsSL \
        https://github.com/JetBrains/kotlin/releases/download/v2.2.21/kotlin-compiler-2.2.21.zip \
        -o "$tools/kotlin.zip"
    unzip -q "$tools/kotlin.zip" -d "$tools"
    rm -- "$tools/kotlin.zip"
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

    m12_install_dotnet "$tools/dotnet" "osx-$dart_arch"
    dotnet_info=$("$DOTNET" --info)
    grep -Eq "Architecture:[[:space:]]+$dart_arch[[:space:]]*$" <<< "$dotnet_info"
    m12_require_commands jq mvn "$MATURIN" "$KOTLINC" "$JAVA" "$JAVAC" "$JAR" "$DOTNET" "$SWIFT_BIN/swiftc"
    "$PYTHON" -c 'import ensurepip, venv, wheel, yaml'
fi

if [[ $batch == swift-ios ]]; then
    [[ $(rustc --print host-tuple) == "$rust_arch-apple-darwin" ]]
    if [[ -z ${OPENFOOD_SWIFT_ARCHIVES:-} ]]; then
        rustup target add aarch64-apple-darwin x86_64-apple-darwin aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
    fi
fi
if [[ $batch == simulator ]]; then
    flutter --version
    flutter precache --ios
fi

xcode=$(xcodebuild -version | sed -n '1p')
swift_version=$(swiftc --version | sed -n '1s/.*Apple Swift version \([0-9.][0-9.]*\).*/Swift \1/p')
{
    sw_vers
    xcodebuild -version
    swiftc --version
    rustc --version
    if [[ $batch == simulator ]]; then
        flutter --version
    elif [[ $batch != swift-ios ]]; then
        node --version
        dart --version
        "$WASM_BINDGEN" --version
    fi
    if [[ $batch == desktop || $batch == desktop-continuation ]]; then
        "$PYTHON" --version
        "$JAVA" -version 2>&1
        "$DOTNET" --version
    fi
} > "$stage/toolchains.txt"

provenance_toolchains=(--toolchain "$xcode" --toolchain "Rust $(rustc --version | cut -d' ' -f2) $rust_arch-apple-darwin")
if [[ -n $swift_version ]]; then
    provenance_toolchains+=(--toolchain "$swift_version")
fi
if [[ $batch == desktop || $batch == desktop-continuation ]]; then
    {
        printf '%s\n' "$xcode"
        if [[ -n $swift_version ]]; then printf '%s\n' "$swift_version"; fi
        printf 'Rust %s %s-apple-darwin\n' "$(rustc --version | cut -d' ' -f2)" "$rust_arch"
        printf 'Node %s darwin-%s\n' "$(node -e 'process.stdout.write(process.version)')" "$dart_arch"
        printf 'CPython %s %s\n' "$("$PYTHON" -c 'import platform, sys; sys.stdout.write(platform.python_version())')" "$dart_arch"
        printf 'Dart %s macos_%s\n' "$(cut -d' ' -f4 <<< "$dart_version")" "$dart_arch"
        printf 'JVM 17 Kotlin 2.2.21 darwin-%s\n' "$jna_arch"
        printf 'dotnet %s osx-%s\n' "$("$DOTNET" --version | tr -d '\r')" "$dart_arch"
    } > "$stage/logs/toolchains.txt"
    provenance_toolchains=()
    while IFS= read -r label; do
        provenance_toolchains+=(--toolchain "$label")
    done < "$stage/logs/toolchains.txt"
fi

if [[ $stage_only == 1 ]]; then
    "${PYTHON:-python3}" - "$stage/.m12-finalize-meta.json" "$batch" "$channel" "apple-$batch-$arch" "$candidate" "$revision" \
        "${OPENFOOD_APPLE_SWIFT_IOS:-0}" "${provenance_toolchains[@]}" <<'PY'
import json
from pathlib import Path
import sys

out = Path(sys.argv[1])
batch, channel, target, candidate, revision, swift_ios = sys.argv[2:8]
raw = sys.argv[8:]
toolchains = [raw[i + 1] for i in range(0, len(raw), 2) if raw[i] == "--toolchain"]
out.write_text(json.dumps({
    "batch": batch,
    "channel": channel,
    "target": target,
    "candidate": candidate,
    "revision": revision,
    "swift_ios": swift_ios == "1",
    "toolchains": toolchains,
}, indent=2) + "\n", encoding="utf-8")
PY
    bash scripts/test/m12-apple.sh "$batch" "$stage" 2>&1 | tee "$stage/validation.log"
    date -u +%Y-%m-%dT%H:%M:%SZ > "$stage/.m12-validation-complete"
    exit 0
fi

bash scripts/test/m12-apple.sh "$batch" "$stage" 2>&1 | tee "$stage/validation.log"
"${PYTHON:-python3}" scripts/test/m12-evidence.py record --stage "$stage" --candidate "$candidate" --revision "$revision" \
    --channel "$channel" --target "apple-$batch-$arch" ${provenance_toolchains[@]+"${provenance_toolchains[@]}"}
"${PYTHON:-python3}" scripts/test/m12-evidence.py verify --stage "$stage" --candidate "$candidate" --revision "$revision" \
    --channel "$channel" --target "apple-$batch-$arch"
if [[ $channel == Codemagic ]]; then
    bundle_dir="$root/target/m12-evidence"
    bundle_name="m12-apple-$batch-$arch-$revision.tar.gz"
    if [[ -e $bundle_dir/$bundle_name || -L $bundle_dir/$bundle_name || -e $bundle_dir/$bundle_name.sha256 || -L $bundle_dir/$bundle_name.sha256 ]]; then
        printf 'Codemagic evidence archive already exists: %s\n' "$bundle_dir/$bundle_name" >&2
        exit 2
    fi
    COPYFILE_DISABLE=1 tar -czf "$bundle_dir/$bundle_name" -C "$bundle_dir" "$batch"
    (cd -- "$bundle_dir" && shasum -a 256 "$bundle_name" > "$bundle_name.sha256" && shasum -a 256 -c "$bundle_name.sha256")
fi
