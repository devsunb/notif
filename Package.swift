// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "notif",
    platforms: [.macOS(.v10_15)],
    products: [
        .executable(name: "notif", targets: ["NotifApp"])
    ],
    targets: [
        .executableTarget(
            name: "NotifApp",
            path: "Sources/NotifApp"
        ),
        .testTarget(
            name: "NotifTests",
            dependencies: ["NotifApp"],
            path: "Tests/NotifTests"
        )
    ]
)
