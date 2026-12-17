// swift-tools-version: 5.8
import PackageDescription

let package = Package(
    name: "HiddenIsland",
    platforms: [.macOS(.v13)],
    products: [.library(name: "IslandCore", targets: ["IslandCore"]), .executable(name: "HiddenIsland", targets: ["HiddenIsland"])],
    targets: [
        .target(name: "IslandCore"),
        .executableTarget(name: "HiddenIsland", dependencies: ["IslandCore"], exclude: ["OverlayController 2.swift"]),
        .testTarget(name: "IslandCoreTests", dependencies: ["IslandCore"])
    ]
)
