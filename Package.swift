// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "UnlockMe",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "UnlockMeCore", targets: ["UnlockMeCore"]),
        .executable(name: "UnlockMeApp", targets: ["UnlockMeApp"])
    ],
    targets: [
        .target(name: "UnlockMeCore"),
        .executableTarget(
            name: "UnlockMeApp",
            dependencies: ["UnlockMeCore"]
        ),
        .testTarget(
            name: "UnlockMeCoreTests",
            dependencies: ["UnlockMeCore"]
        )
    ]
)
