// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WeShirtRoomCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "WeShirtRoomCore", targets: ["WeShirtRoomCore"]),
    ],
    targets: [
        .target(
            name: "WeShirtRoomCore",
            path: "Sources/WeShirtRoomCore"
        ),
        .testTarget(
            name: "WeShirtRoomCoreTests",
            dependencies: ["WeShirtRoomCore"],
            path: "Tests/WeShirtRoomCoreTests"
        ),
    ]
)
