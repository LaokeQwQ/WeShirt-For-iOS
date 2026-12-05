// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WeShirtRoomMetal",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "WeShirtRoomMetal", targets: ["WeShirtRoomMetal"]),
    ],
    dependencies: [
        .package(path: "../WeShirtRoomCore"),
    ],
    targets: [
        .target(
            name: "WeShirtRoomShaderTypes",
            path: "Sources/WeShirtRoomShaderTypes",
            publicHeadersPath: "include"
        ),
        .target(
            name: "WeShirtRoomMetal",
            dependencies: [
                .product(name: "WeShirtRoomCore", package: "WeShirtRoomCore"),
                "WeShirtRoomShaderTypes",
            ],
            path: "Sources/WeShirtRoomMetal",
            resources: [
                .copy("Shaders"),
            ]
        ),
        .testTarget(
            name: "WeShirtRoomMetalTests",
            dependencies: [
                "WeShirtRoomMetal",
                "WeShirtRoomShaderTypes",
                .product(name: "WeShirtRoomCore", package: "WeShirtRoomCore"),
            ],
            path: "Tests/WeShirtRoomMetalTests"
        ),
    ]
)
