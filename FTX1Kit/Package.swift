// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FTX1Kit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "FTX1Kit", targets: ["FTX1Kit", "MorseKit"]),
        .executable(name: "ftx1-tool", targets: ["ftx1-tool"]),
    ],
    targets: [
        .target(name: "FTX1Kit", dependencies: ["MorseKit"]),
        // Always optimised: it re-reads recent keying as each letter arrives.
        .target(name: "MorseKit", swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .executableTarget(name: "ftx1-tool", dependencies: ["FTX1Kit", "MorseKit"]),
        .testTarget(name: "FTX1KitTests", dependencies: ["FTX1Kit"]),
        .testTarget(name: "MorseKitTests", dependencies: ["MorseKit"], resources: [.copy("Recordings")]),
    ]
)
