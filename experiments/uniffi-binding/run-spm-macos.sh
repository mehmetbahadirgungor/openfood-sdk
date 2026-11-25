#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$root"
cargo build --locked --target-dir "$work/target"
build="$work/target/debug"
package="$work/Binding"
consumer="$work/Consumer"
mkdir -p "$package/Sources/OpenFoodPocBinding" "$consumer/Sources/Consumer" "$work/headers"
"$build/generate" generate --library "$build/libopenfood_poc_uniffi.dylib" \
  --language swift --out-dir "$work/generated" --no-format
cp "$work/generated/openfood_poc_uniffiFFI.h" "$work/headers/"
cp "$work/generated/openfood_poc_uniffiFFI.modulemap" "$work/headers/module.modulemap"
cp "$work/generated/openfood_poc_uniffi.swift" "$package/Sources/OpenFoodPocBinding/"
cp "$root/Package.swift" "$package/"
cp "$root/Consumer.swift" "$consumer/Sources/Consumer/"
slices=(-library "$build/libopenfood_poc_uniffi.a" -headers "$work/headers")
if [[ "${BUILD_IOS_SLICES:-0}" == 1 ]]; then
  for target in aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios; do
    rustup target add "$target"
    cargo rustc --locked --lib --crate-type staticlib --target "$target" --target-dir "$work/target"
  done
  mkdir "$work/simulator"
  xcrun lipo -create \
    "$work/target/aarch64-apple-ios-sim/debug/libopenfood_poc_uniffi.a" \
    "$work/target/x86_64-apple-ios/debug/libopenfood_poc_uniffi.a" \
    -output "$work/simulator/libopenfood_poc_uniffi.a"
  slices+=(-library "$work/target/aarch64-apple-ios/debug/libopenfood_poc_uniffi.a" -headers "$work/headers")
  slices+=(-library "$work/simulator/libopenfood_poc_uniffi.a" -headers "$work/headers")
fi
xcodebuild -create-xcframework "${slices[@]}" -output "$package/RustBinding.xcframework"
cat > "$consumer/Package.swift" <<'SWIFT'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "Consumer",
    platforms: [.macOS(.v13)],
    dependencies: [.package(name: "Binding", path: "../Binding")],
    targets: [
        .executableTarget(
            name: "Consumer",
            dependencies: [.product(name: "OpenFoodPocBinding", package: "Binding")]
        )
    ]
)
SWIFT
cd "$consumer"
PATH=/usr/bin:/bin /usr/bin/swift run Consumer
if [[ "${RUN_IOS_SIM:-0}" == 1 ]]; then
  case "$(uname -m)" in
    arm64) simulator_target=aarch64-apple-ios-sim ;;
    x86_64) simulator_target=x86_64-apple-ios ;;
  esac
  bash "$root/run-ios-simulator.sh" "$work/generated" \
    "$work/target/$simulator_target/debug/libopenfood_poc_uniffi.a" "$root/Consumer.swift"
fi
