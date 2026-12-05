// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WeShirtCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "WeShirtCore", targets: ["WeShirtCore"]),
    ],
    targets: [
        .target(
            name: "WeShirtCore",
            swiftSettings: [
                .enableUpcomingFeature("ExistentialAny"),
            ]
        ),
        .testTarget(
            name: "WeShirtCoreTests",
            dependencies: ["WeShirtCore"]
        ),
    ]
)
