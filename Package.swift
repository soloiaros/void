// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Void",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "VoidCore"),
        .executableTarget(name: "Void", dependencies: ["VoidCore"]),
        .executableTarget(name: "voidcli", dependencies: ["VoidCore"]),
        .testTarget(name: "VoidCoreTests", dependencies: ["VoidCore"]),
    ]
)
