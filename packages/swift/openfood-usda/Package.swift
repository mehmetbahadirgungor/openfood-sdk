// swift-tools-version: 6.0
import PackageDescription

#if os(macOS)
let native = Target.binaryTarget(name: "OpenFoodUsdaNative", path: "Native/OpenFoodUsdaNative.xcframework")
#else
let native = Target.systemLibrary(name: "OpenFoodUsdaNative", pkgConfig: "openfood-swift-usda")
#endif

let package = Package(
    name: "openfood-usda",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [.library(name: "OpenFoodUsda", targets: ["OpenFoodUsda"])],
    dependencies: [.package(path: "../openfood")],
    targets: [
        native,
        .target(name: "OpenFoodUsda", dependencies: ["OpenFoodUsdaNative", .product(name: "OpenFood", package: "openfood")]),
    ]
)
