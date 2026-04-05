// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "tno",
    platforms: [.macOS(.v10_15)],
    products: [
        .executable(name: "tno", targets: ["TnoApp"])
    ],
    targets: [
        .executableTarget(
            name: "TnoApp",
            path: "Sources/TnoApp"
        ),
        .testTarget(
            name: "TnoTests",
            dependencies: ["TnoApp"],
            path: "Tests/TnoTests"
        )
    ]
)
