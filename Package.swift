// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SnowyPenguin",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "SnowyPenguin", targets: ["SnowyPenguin"]),
        .library(name: "SnowyPenguinCore", targets: ["SnowyPenguinCore"])
    ],
    targets: [
        .target(
            name: "SnowyPenguinCore",
            path: "Sources/SnowyPenguinCore"
        ),
        .executableTarget(
            name: "SnowyPenguin",
            dependencies: ["SnowyPenguinCore"],
            path: "Sources/SnowyPenguin",
            resources: [
                .copy("Resources/PenguinSprites")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("SpriteKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("IOKit"),
                .linkedFramework("Security"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreVideo")
            ]
        ),
        .testTarget(
            name: "SnowyPenguinCoreTests",
            dependencies: ["SnowyPenguinCore"],
            path: "Tests/SnowyPenguinCoreTests"
        )
    ]
)
