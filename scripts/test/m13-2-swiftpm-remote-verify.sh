#!/usr/bin/env bash
set -euo pipefail

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
root=$PWD
if [[ $(uname -s) != Darwin ]]; then
    printf '%s\n' 'm13-2-swiftpm-remote-verify.sh requires macOS.' >&2
    exit 1
fi
if [[ $# -lt 1 || $# -gt 2 ]]; then
    printf 'Usage: %s <swift-tarball-dir> [output-stage-dir]\n' "$0" >&2
    exit 2
fi
archives=$(cd -- "$1" && pwd)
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

stage="${2:-$work/swiftpm-remote}"
python3 scripts/release/prepare-swiftpm-release.py build \
    --swift-archive-dir "$archives" \
    --output "$stage"

swift=$(command -v -- "${SWIFT:-swift}")
swift_bin=$(cd -- "$(dirname -- "$swift")" && pwd)

echo "=== 1. Verify swift package compute-checksum matches SHA-256 byte-for-byte ==="
for name in OpenFoodBridgeFFI OpenFoodOffNative OpenFoodUsdaNative; do
    zip_file="$stage/xcframeworks/${name}-0.1.0.xcframework.zip"
    swift_sum=$("$swift" package compute-checksum "$zip_file")
    expected_sum=$(awk -v f="${name}-0.1.0.xcframework.zip" '$2 == f { print $1 }' "$stage/XCFRAMEWORK-SHA256SUMS.txt")
    if [[ -z $expected_sum || $swift_sum != "$expected_sum" ]]; then
        printf 'Checksum mismatch for %s: swift=%s expected=%s\n' "$zip_file" "$swift_sum" "$expected_sum" >&2
        exit 1
    fi
    printf 'PASS swift package compute-checksum %s = %s\n' "${name}-0.1.0.xcframework.zip" "$swift_sum"
done

echo "=== 2. Verify production remote Package.swift manifests via swift package dump-package ==="
python3 - "$swift" "$stage" <<'PY'
import json
from pathlib import Path
import subprocess
import sys

swift_bin = sys.argv[1]
stage = Path(sys.argv[2])
manifest = json.loads((stage / "swiftpm-manifest.json").read_text(encoding="utf-8"))

for repo_name, meta in manifest["packages"].items():
    repo_dir = stage / "repos" / repo_name
    dumped = json.loads(
        subprocess.check_output([swift_bin, "package", "dump-package"], cwd=repo_dir, text=True)
    )
    assert dumped["name"] == repo_name, (repo_name, dumped["name"])
    targets = {t["name"]: t for t in dumped["targets"]}
    bt = targets[meta["xcframework"]]
    assert bt["type"] == "binary", bt
    assert bt["url"] == meta["binary_target_url"], bt
    assert bt["checksum"] == meta["xcframework_zip_sha256"], bt
    if repo_name != "openfood-swift":
        deps = dumped.get("dependencies", [])
        assert any(
            d.get("sourceControl", [{}])[0].get("location", {}).get("remote", [{}])[0].get("urlString")
            == "https://github.com/mehmetbahadirgungor/openfood-swift.git"
            for d in deps
        ), deps
    print(f"PASS swift package dump-package {repo_name} (binaryTarget URL + checksum verified)")
PY

echo "=== 3. Verify ditto -xk extraction, symlink preservation, Mach-O slices & codesign ==="
extract_root="$work/extracted"
mkdir -p "$extract_root"
for name in OpenFoodBridgeFFI OpenFoodOffNative OpenFoodUsdaNative; do
    mkdir -p "$extract_root/$name"
    /usr/bin/ditto -xk "$stage/xcframeworks/${name}-0.1.0.xcframework.zip" "$extract_root/$name"
    test -f "$extract_root/$name/${name}.xcframework/Info.plist"
    if [[ $name == OpenFoodBridgeFFI ]]; then
        lipo -info "$extract_root/$name/OpenFoodBridgeFFI.xcframework/macos-arm64_x86_64/libopenfood_uniffi.a" | grep -q 'arm64'
        lipo -info "$extract_root/$name/OpenFoodBridgeFFI.xcframework/macos-arm64_x86_64/libopenfood_uniffi.a" | grep -q 'x86_64'
        lipo -info "$extract_root/$name/OpenFoodBridgeFFI.xcframework/ios-arm64/libopenfood_uniffi.a" | grep -q 'arm64'
        lipo -info "$extract_root/$name/OpenFoodBridgeFFI.xcframework/ios-arm64_x86_64-simulator/libopenfood_uniffi.a" | grep -q 'arm64'
        lipo -info "$extract_root/$name/OpenFoodBridgeFFI.xcframework/ios-arm64_x86_64-simulator/libopenfood_uniffi.a" | grep -q 'x86_64'
    else
        fw="$extract_root/$name/${name}.xcframework/macos-arm64_x86_64/${name}.framework"
        for link in Versions/Current Headers Modules Resources "$name"; do
            test -L "$fw/$link"
        done
        /usr/bin/codesign --verify --strict "$fw"
        lipo -info "$fw/Versions/A/$name" | grep -q 'arm64'
        lipo -info "$fw/Versions/A/$name" | grep -q 'x86_64'
    fi
    printf 'PASS ditto extraction & Mach-O verification: %s\n' "$name"
done

echo "=== 4. Verify semantic-version Git tag 0.1.0 resolution & Rust-free consumers ==="
gitroot="$work/git-repos"
mkdir -p "$gitroot"
for repo_name in openfood-swift openfood-off-swift openfood-usda-swift; do
    case "$repo_name" in
        openfood-swift) xcf=OpenFoodBridgeFFI ;;
        openfood-off-swift) xcf=OpenFoodOffNative ;;
        openfood-usda-swift) xcf=OpenFoodUsdaNative ;;
    esac
    src="$work/src-$repo_name"
    cp -R "$stage/repos/$repo_name" "$src"
    mkdir -p "$src/Native"
    /usr/bin/ditto -xk "$stage/xcframeworks/${xcf}-0.1.0.xcframework.zip" "$src/Native"
    # Switch binaryTarget to extracted xcframework path and repo base URL to local bare Git URL
    # so SwiftPM exercises real Git clone + semver tag 0.1.0 resolution + openfood-swift identity offline.
    python3 - "$src/Package.swift" "$xcf" "$gitroot" <<'PY'
from pathlib import Path
import re
import sys

p = Path(sys.argv[1])
xcf = sys.argv[2]
gitroot = sys.argv[3]
text = p.read_text(encoding="utf-8")
text = re.sub(
    r'Target\.binaryTarget\(\s*name:\s*"' + re.escape(xcf) + r'",\s*url:\s*"[^"]+",\s*checksum:\s*"[^"]+"\s*\)',
    f'Target.binaryTarget(name: "{xcf}", path: "Native/{xcf}.xcframework")',
    text,
    flags=re.S,
)
text = text.replace(
    'https://github.com/mehmetbahadirgungor/openfood-swift.git',
    f'file://{gitroot}/openfood-swift.git',
)
p.write_text(text, encoding="utf-8")
PY
    git -C "$src" init -q -b main
    git -C "$src" config user.name "OpenFood Release Verification"
    git -C "$src" config user.email "release-verify@openfood.invalid"
    git -C "$src" add .
    git -C "$src" commit -q -m "Release 0.1.0"
    git -C "$src" tag -a 0.1.0 -m "0.1.0"
    git clone -q --bare "$src" "$gitroot/$repo_name.git"
done

# Deterministic closed-socket TLS endpoint for installed_providers.swift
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
for _ in {1..100}; do
    if [[ -s "$work/port" ]]; then break; fi
    sleep 0.05
done
read -r port < "$work/port"
export OPENFOOD_FIXTURE_HTTPS_URL="https://127.0.0.1:$port"

mkdir -p "$work/bin"
for command in ar as bash cat cc clang cp dirname dsymutil env git ld lipo mkdir nm pwd realpath readlink sh uname xcodebuild xcrun; do
    path=$(type -P -- "$command" || true)
    if [[ -n $path ]]; then ln -s -- "$path" "$work/bin/$command"; fi
done

run_remote_consumer() {
    local mode=$1
    shift
    local dir="$work/consumer-$mode"
    local pkgspec=".package(url: \"file://$gitroot/openfood-swift.git\", from: \"0.1.0\"),"
    local deps='.product(name: "OpenFood", package: "openfood-swift"),'
    mkdir -p "$dir/Sources/Fixture"
    for repo in "$@"; do
        pkgspec+=".package(url: \"file://$gitroot/$repo.git\", from: \"0.1.0\"),"
        case "$repo" in
            openfood-off-swift) deps+='.product(name: "OpenFoodOff", package: "openfood-off-swift"),' ;;
            openfood-usda-swift) deps+='.product(name: "OpenFoodUsda", package: "openfood-usda-swift"),' ;;
        esac
    done
    if [[ $mode == core ]]; then
        cp packages/swift/openfood/Tests/client_consumer.swift "$dir/Sources/Fixture/Fixture.swift"
    else
        cp packages/swift/tests/installed_providers.swift "$dir/Sources/Fixture/Fixture.swift"
    fi
    cat > "$dir/Package.swift" <<SWIFT
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "Fixture",
    platforms: [.macOS(.v13)],
    dependencies: [$pkgspec],
    targets: [.executableTarget(name: "Fixture", dependencies: [$deps])]
)
SWIFT
    (
        export PATH="$swift_bin:$work/bin"
        unset ALL_PROXY HTTPS_PROXY HTTP_PROXY all_proxy https_proxy http_proxy
        if command -v cargo >/dev/null || command -v rustc >/dev/null || command -v rustup >/dev/null; then
            printf '%s\n' 'Rust tooling must be absent from SwiftPM remote consumer PATH.' >&2
            exit 1
        fi
        cd -- "$dir"
        "$swift" run -Xswiftc -warnings-as-errors Fixture "$root/tests/fixtures/common/food.json"
    )
    printf 'PASS remote SwiftPM consumer (%s)\n' "$mode"
}

run_remote_consumer core
run_remote_consumer off openfood-off-swift
run_remote_consumer usda openfood-usda-swift
run_remote_consumer both openfood-off-swift openfood-usda-swift
echo "ALL Decision B2 remote SwiftPM verification checks PASSED."
