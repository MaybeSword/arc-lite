// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "ArcLite",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "ArcLite",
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
    ]
)
