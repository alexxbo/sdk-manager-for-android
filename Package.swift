// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "sdk-manager-for-android",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "AndroidManager", targets: ["AndroidManager"]),
        .library(name: "AndroidManagerCore", targets: ["AndroidManagerCore"]),
    ],
    targets: [
        .target(name: "AndroidManagerCore"),
        .executableTarget(name: "AndroidManager", dependencies: ["AndroidManagerCore"], resources: [.copy("Resources/Fonts")]),
        .testTarget(name: "AndroidManagerTests", dependencies: ["AndroidManager", "AndroidManagerCore"]),
        .testTarget(
            name: "AndroidManagerCoreTests",
            dependencies: ["AndroidManagerCore", "AndroidManager"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
