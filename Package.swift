// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Octofari",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "OctofariCore", targets: ["OctofariCore"]),
        .executable(name: "Octofari", targets: ["Octofari"])
    ],
    targets: [
        .target(
            name: "OctofariCore",
            dependencies: [],
            path: "Sources/OctofariCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .executableTarget(
            name: "Octofari",
            dependencies: ["OctofariCore"],
            path: "Sources/Octofari"
        ),
        .testTarget(
            name: "OctofariCoreTests",
            dependencies: ["OctofariCore"],
            path: "Tests/OctofariCoreTests"
        )
    ]
)
