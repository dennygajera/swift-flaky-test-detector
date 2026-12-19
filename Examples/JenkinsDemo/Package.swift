// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FlakyTestDemo",
    platforms: [.macOS(.v12), .iOS(.v15)],
    products: [.library(name: "DemoApp", targets: ["DemoApp"])],
    targets: [
        .target(name: "DemoApp"),
        .testTarget(name: "DemoAppTests", dependencies: ["DemoApp"])
    ]
)
