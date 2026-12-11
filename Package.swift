// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "dev-events-xcode-publisher",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "devevents-xcode", targets: ["devevents-xcode"])
    ],
    dependencies: [
        // Pinned exactly: 2.13.0 is the latest stable release and supports
        // macOS 14. The 3.0 line needs macOS 15 and is still a release
        // candidate.
        .package(url: "https://github.com/swift-server-community/mqtt-nio.git", exact: "2.13.0"),
        // Used directly for NIOCore's ByteBuffer and TimeAmount (part of
        // mqtt-nio's API) and for NIOTSEventLoopGroup, which keeps TLS on
        // Network.framework. Same pin policy as mqtt-nio; Dependabot bumps
        // all three.
        .package(url: "https://github.com/apple/swift-nio.git", exact: "2.105.3"),
        .package(url: "https://github.com/apple/swift-nio-transport-services.git", exact: "1.28.0"),
        // Reads and writes the YAML settings file. Same pin policy.
        .package(url: "https://github.com/jpsim/Yams.git", exact: "6.3.0"),
    ],
    targets: [
        .target(name: "DevEventsCore", dependencies: [.product(name: "Yams", package: "Yams")]),
        .target(
            name: "DevEventsXcode",
            dependencies: [
                "DevEventsCore",
                .product(name: "MQTTNIO", package: "mqtt-nio"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOTransportServices", package: "swift-nio-transport-services"),
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreServices"),
                .linkedFramework("Network"),
                .linkedFramework("Security"),
            ]
        ),
        .executableTarget(name: "devevents-xcode", dependencies: ["DevEventsXcode", "DevEventsCore"]),
        .testTarget(name: "DevEventsCoreTests", dependencies: ["DevEventsCore"]),
        .testTarget(
            name: "DevEventsXcodeTests",
            dependencies: [
                "DevEventsXcode",
                "DevEventsCore",
                .product(name: "MQTTNIO", package: "mqtt-nio"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOTransportServices", package: "swift-nio-transport-services"),
            ]
        ),
    ]
)
