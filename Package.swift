// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PaperlessDiary",
    defaultLocalization: "ru",
    platforms: [
        .iOS(.v18),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "DiaryCore",
            targets: ["DiaryCore"]
        )
    ],
    targets: [
        .target(
            name: "DiaryCore",
            path: "Sources/DiaryCore"
        ),
        .testTarget(
            name: "DiaryCoreTests",
            dependencies: ["DiaryCore"],
            path: "Tests/DiaryCoreTests"
        )
    ]
)
