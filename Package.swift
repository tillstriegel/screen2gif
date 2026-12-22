// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "screen2gif",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "Media"),
        .executableTarget(name: "Studio", dependencies: ["Media"]),
        .testTarget(name: "MediaTests", dependencies: ["Media"])
    ]
)
