// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "swift-flaky-test-detector",
    platforms: [.macOS(.v12)],
    products: [
        .executable(name: "flaky-test-detector", targets: ["FlakyTestCLI"])
    ],
    targets: [
        .target(name: "FlakyTestDetector"),
        .executableTarget(name: "FlakyTestCLI", dependencies: ["FlakyTestDetector"]),
        .testTarget(
            name: "FlakyTestDetectorTests",
            dependencies: ["FlakyTestDetector"],
            resources: [.copy("Fixtures")]
        )
    ]
)
