#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
swift=$(command -v -- "${SWIFT:-swift}")
swift_bin=$(cd -- "$(dirname -- "$swift")" && pwd)
work=$(mktemp -d)
listener_pid=''
cleanup() {
    if [[ -n $listener_pid ]]; then
        kill "$listener_pid" 2>/dev/null || true
        wait "$listener_pid" 2>/dev/null || true
    fi
    rm -rf -- "$work"
}
trap cleanup EXIT
build_system=()
if [[ -n ${SWIFT_PACKAGE_BUILD_SYSTEM:-} ]]; then
    build_system=(--build-system "$SWIFT_PACKAGE_BUILD_SYSTEM")
fi
if [[ $# == 1 ]]; then
    archives=$(cd -- "$1" && pwd)
else
    archives="$work/dist"
    bash scripts/package/swift.sh "$archives"
fi

mkdir -p "$work/bin"
for command in ar as bash cat cc clang cp dirname dsymutil env git ld ld.gold ld.lld ld64.lld \
    lipo mkdir nm pkg-config pwd realpath readlink sh uname xcodebuild xcrun; do
    path=$(type -P -- "$command" || true)
    if [[ -n $path ]]; then ln -s -- "$path" "$work/bin/$command"; fi
done

# Accept and terminate the TLS connection so the transport failure is deterministic.
python3 - "$work/port" <<'PY' &
from pathlib import Path
from socket import AF_INET, SOCK_STREAM, socket
from sys import argv

with socket(AF_INET, SOCK_STREAM) as listener:
    listener.bind(("127.0.0.1", 0))
    listener.listen()
    Path(argv[1]).write_text(f"{listener.getsockname()[1]}\n", encoding="ascii")
    while True:
        client, _ = listener.accept()
        client.close()
PY
listener_pid=$!
for attempt in {1..100}; do
    if [[ -s "$work/port" ]]; then break; fi
    sleep 0.05
done
read -r port < "$work/port"
export OPENFOOD_FIXTURE_HTTPS_URL="https://127.0.0.1:$port"

run_consumer() {
    local mode=$1
    shift
    local directory="$work/$mode" package product
    local pkgspec='' native_libs='' pkg_config=''
    local dependencies='.product(name: "OpenFood", package: "openfood"),'
    mkdir -p "$directory/app/Sources/Fixture"
    for package in openfood "$@"; do
        tar -C "$directory" -xf "$archives/$package-swift-0.1.0.tar.gz"
        test -s "$directory/$package/LICENSE-MIT" \
            && test -s "$directory/$package/LICENSE-APACHE" \
            && test -s "$directory/$package/THIRD_PARTY_NOTICES.txt"
        pkgspec+=".package(path: \"../$package\"),"
        if [[ $(uname -s) == Linux ]]; then
            native_libs+="${native_libs:+:}$directory/$package/Native/lib"
            pkg_config+="${pkg_config:+:}$directory/$package/Native/lib/pkgconfig"
        fi
        case "$package" in
            openfood-off) product=OpenFoodOff ;;
            openfood-usda) product=OpenFoodUsda ;;
            *) continue ;;
        esac
        dependencies+=".product(name: \"$product\", package: \"$package\"),"
    done
    if [[ $mode == core ]]; then
        cp packages/swift/openfood/Tests/client_consumer.swift "$directory/app/Sources/Fixture/Fixture.swift"
    else
        cp packages/swift/tests/installed_providers.swift "$directory/app/Sources/Fixture/Fixture.swift"
    fi

    cat > "$directory/app/Package.swift" <<SWIFT
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "Fixture",
    platforms: [.macOS(.v13)],
    dependencies: [$pkgspec],
    targets: [.executableTarget(name: "Fixture", dependencies: [$dependencies])]
)
SWIFT

    (
        export PATH="$swift_bin:$work/bin"
        export PKG_CONFIG_PATH="$pkg_config"
        export LD_LIBRARY_PATH="${native_libs}${LD_LIBRARY_PATH:+${native_libs:+:}$LD_LIBRARY_PATH}"
        unset ALL_PROXY HTTPS_PROXY HTTP_PROXY all_proxy https_proxy http_proxy
        if command -v cargo >/dev/null || command -v rustc >/dev/null || command -v rustup >/dev/null; then
            printf '%s\n' 'Rust tooling must be absent from the SwiftPM consumer PATH.' >&2
            exit 1
        fi
        cd -- "$directory/app"
        "$swift" run ${build_system[@]+"${build_system[@]}"} -Xswiftc -warnings-as-errors Fixture "$root/tests/fixtures/common/food.json"
    )
}

run_consumer core
run_consumer off openfood-off
run_consumer usda openfood-usda
run_consumer both openfood-off openfood-usda

# Run deterministic positive responses through the same provider binaries installed above.
case "$(uname -s)" in
    Linux)
        off="$work/both/openfood-off/Native/lib/libopenfood_off_native.so"
        usda="$work/both/openfood-usda/Native/lib/libopenfood_usda_native.so"
        ;;
    Darwin)
        native=Native
        off="$work/both/openfood-off/$native/OpenFoodOffNative.xcframework/macos-arm64_x86_64/OpenFoodOffNative.framework/OpenFoodOffNative"
        usda="$work/both/openfood-usda/$native/OpenFoodUsdaNative.xcframework/macos-arm64_x86_64/OpenFoodUsdaNative.framework/OpenFoodUsdaNative"
        ;;
esac
OPENFOOD_OFF_LIBRARY="$off" OPENFOOD_USDA_LIBRARY="$usda" \
    cargo test --locked -p openfood-provider-native --test libraries -- --ignored
