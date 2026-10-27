// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "ArcLite",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "ArcLiteImport",
            path: "Sources/ArcLiteImport"
        ),
        .executableTarget(
            name: "ArcLite",
            dependencies: ["ArcLiteImport"],
            path: "Sources/ArcLite",
            linkerSettings: [
                .linkedFramework("WebKit"),
                .linkedFramework("QuickLookThumbnailing"),
            ]
        ),
        .testTarget(
            name: "ArcLiteTests",
            dependencies: ["ArcLite"],
            path: "Tests/ArcLiteTests"
        ),
        .testTarget(
            name: "ArcLiteImportTests",
            dependencies: ["ArcLiteImport"],
            path: "Tests/ArcLiteImportTests",
            resources: [.copy("Fixtures")]
        ),
    ]
)
