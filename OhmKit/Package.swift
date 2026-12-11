// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OhmKit",
    platforms: [
        .iOS("27.0"),
        .macOS("27.0"),
    ],
    products: [
        .library(name: "OhmKit", targets: ["OhmKit"]),
    ],
    targets: [
        .target(name: "OhmKit"),
        .testTarget(name: "OhmKitTests", dependencies: ["OhmKit"]),
    ]
)
