// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "screen2gif",
    platforms: [.macOS("15.0")],
    targets: [
        .target(name: "Media"),
        .executableTarget(name: "Studio", dependencies: ["Media"]),
        .executableTarget(name: "Checks", dependencies: ["Media"], path: "Tests", exclude: ["MediaTests"]),
        .testTarget(name: "MediaTests", dependencies: ["Media", "Studio"])
    ]
)
