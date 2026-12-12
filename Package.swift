// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "GlowControl",
    platforms: [.macOS(.v14)],
    targets: [
        // Hardware-facing code with no UI: protocol, serial port, USB discovery.
        .target(name: "GlowCore"),
        // The SwiftUI app.
        .executableTarget(name: "GlowControl", dependencies: ["GlowCore"]),
        .testTarget(name: "GlowCoreTests", dependencies: ["GlowCore"]),
    ]
)
