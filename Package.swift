// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "PhotoGrinder",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "PhotoGrinderCore",
            targets: ["PhotoGrinderCore"]
        )
    ],
    targets: [
        .target(
            name: "PhotoGrinderCore",
            path: "PhotoGrinder/Core"
        ),
        .testTarget(
            name: "PhotoGrinderCoreTests",
            dependencies: ["PhotoGrinderCore"],
            path: "Tests/PhotoGrinderCoreTests"
        )
    ]
)
