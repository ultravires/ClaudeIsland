// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ClaudeIsland",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ClaudeIsland", targets: ["ClaudeIsland"]),
        .library(name: "IslandCore", targets: ["IslandCore"]),
    ],
    targets: [
        .target(name: "IslandCore", path: "Sources/IslandCore"),
        .executableTarget(
            name: "ClaudeIsland",
            dependencies: ["IslandCore"],
            path: "Sources/ClaudeIsland"
        ),
        .testTarget(
            name: "IslandCoreTests",
            dependencies: ["IslandCore"],
            path: "Tests/IslandCoreTests"
        ),
    ]
)
