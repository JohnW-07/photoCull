// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PhotoCull",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "PhotoCullCore"),
        .executableTarget(name: "PhotoCull", dependencies: ["PhotoCullCore"]),
        .testTarget(name: "PhotoCullCoreTests", dependencies: ["PhotoCullCore"]),
    ]
)
