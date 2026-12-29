// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacPrivacyCleanApp",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(
            name: "PrivacyCleanerCore",
            targets: ["PrivacyCleanerCore"]
        ),
        .executable(
            name: "MacPrivacyCleanApp",
            targets: ["MacPrivacyCleanApp"]
        ),
    ],
    targets: [
        .target(
            name: "PrivacyCleanerCore",
            path: "Sources/PrivacyCleanerCore"
        ),
        .executableTarget(
            name: "MacPrivacyCleanApp",
            dependencies: ["PrivacyCleanerCore"],
            path: "Sources/MacPrivacyCleanApp"
        ),
        .testTarget(
            name: "PrivacyCleanerCoreTests",
            dependencies: ["PrivacyCleanerCore"],
            path: "Tests/PrivacyCleanerCoreTests"
        ),
    ]
)
