// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DefaultAppsManager",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "DefaultAppsCore", targets: ["DefaultAppsCore"]),
        .executable(name: "DefaultAppsManager", targets: ["DefaultAppsManager"])
    ],
    targets: [
        .target(
            name: "DefaultAppsCore",
            path: "Sources/DefaultAppsCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "DefaultAppsManager",
            dependencies: ["DefaultAppsCore"],
            path: "Sources/DefaultAppsManager",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "DefaultAppsManagerTests",
            dependencies: ["DefaultAppsCore"],
            path: "Tests/DefaultAppsManagerTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
