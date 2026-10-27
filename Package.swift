// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "ArcLite",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "ArcLitePalette",
            path: "Sources/ArcLitePalette"
        ),
        .executableTarget(
            name: "ArcLite",
            dependencies: ["ArcLitePalette"],
            path: "Sources/ArcLite",
            linkerSettings: [
                .linkedFramework("WebKit"),
                .linkedFramework("QuickLookThumbnailing"),
            ]
        ),
        // Synthetic wallpapers shared by both test targets.
        .target(
            name: "PaletteTestSupport",
            dependencies: ["ArcLitePalette"],
            path: "Tests/PaletteTestSupport"
        ),
        .testTarget(
            name: "ArcLiteTests",
            dependencies: ["ArcLite", "PaletteTestSupport"],
            path: "Tests/ArcLiteTests"
        ),
        .testTarget(
            name: "ArcLitePaletteTests",
            dependencies: ["ArcLitePalette", "PaletteTestSupport"],
            path: "Tests/ArcLitePaletteTests"
        ),
    ]
)
