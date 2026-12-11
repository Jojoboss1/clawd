// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ClawdUsage",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ClawdUsage", targets: ["ClawdUsage"]),
    ],
    targets: [
        .target(
            name: "ClawdUsage",
            resources: [.process("Resources")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "ClawdUsageTests",
            dependencies: ["ClawdUsage"],
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
