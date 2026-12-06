// swift-tools-version: 6.0
import PackageDescription

#if os(macOS)
let native = Target.binaryTarget(name: "OpenFoodOffNative", path: "Native/OpenFoodOffNative.xcframework")
#else
let native = Target.systemLibrary(name: "OpenFoodOffNative", pkgConfig: "openfood-swift-off")
#endif

let package = Package(
    name: "openfood-off",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [.library(name: "OpenFoodOff", targets: ["OpenFoodOff"])],
    dependencies: [.package(path: "../openfood")],
    targets: [
        native,
        .target(name: "OpenFoodOff", dependencies: ["OpenFoodOffNative", .product(name: "OpenFood", package: "openfood")]),
    ]
)
