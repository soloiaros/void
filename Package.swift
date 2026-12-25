// swift-tools-version: 5.10
import PackageDescription

// While Void is in beta, the dropdown lists every setting of the shader. Before the first release, copy the final values into
// Tweaks.swift and set this to false: the list goes, and the void always uses the defaults.
let isBeta = true

let package = Package(
    name: "Void",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "VoidCore"),
        .executableTarget(name: "Void", dependencies: ["VoidCore"], swiftSettings: isBeta ? [.define("BETA")] : []),
        .executableTarget(name: "voidcli", dependencies: ["VoidCore"]),
        .testTarget(name: "VoidCoreTests", dependencies: ["VoidCore"]),
    ]
)
