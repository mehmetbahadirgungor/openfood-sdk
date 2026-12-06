// swift-tools-version: 6.0
import PackageDescription

#if os(macOS)
let native = Target.binaryTarget(name: "OpenFoodBridgeFFI", path: "Native/OpenFoodBridgeFFI.xcframework")
let linker: [LinkerSetting] = [.linkedFramework("Security"), .linkedFramework("CoreFoundation")]
#else
let native = Target.systemLibrary(name: "OpenFoodBridgeFFI", pkgConfig: "openfood-swift-core")
let linker: [LinkerSetting] = []
#endif

let package = Package(
    name: "openfood",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [.library(name: "OpenFood", targets: ["OpenFood"])],
    targets: [
        native,
        .target(name: "OpenFoodBridge", dependencies: ["OpenFoodBridgeFFI"], linkerSettings: linker),
        .target(name: "OpenFood", dependencies: ["OpenFoodBridge"]),
    ]
)
