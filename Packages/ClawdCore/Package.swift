// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ClawdCore",
    platforms: [.macOS(.v26)],
    products: [.library(name: "ClawdCore", targets: ["ClawdCore"])],
    targets: [
        .target(name: "ClawdCore", resources: [.process("Resources")]),
        .testTarget(name: "ClawdCoreTests", dependencies: ["ClawdCore"]),
    ]
)
