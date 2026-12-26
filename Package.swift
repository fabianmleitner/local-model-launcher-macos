// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LocalStarter",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LocalStarterCore", targets: ["LocalStarterCore"]),
        .executable(name: "LocalStarter", targets: ["LocalStarter"]),
    ],
    targets: [
        .target(name: "LocalStarterCore"),
        .executableTarget(
            name: "LocalStarter",
            dependencies: ["LocalStarterCore"]
        ),
        .testTarget(name: "LocalStarterCoreTests", dependencies: ["LocalStarterCore"]),
    ]
)
