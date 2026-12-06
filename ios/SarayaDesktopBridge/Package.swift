// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SarayaDesktopBridge",
    platforms: [.iOS(.v15)],
    products: [.library(name: "SarayaDesktopBridge", targets: ["SarayaDesktopBridge"])],
    targets: [
        .target(name: "SarayaDesktopBridge"),
        .testTarget(name: "SarayaDesktopBridgeTests", dependencies: ["SarayaDesktopBridge"], resources: [.process("Fixtures")])
    ],
    swiftLanguageVersions: [.v5]
)
