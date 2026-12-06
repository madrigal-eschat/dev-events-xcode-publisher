// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "dev-events-xcode-publisher",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "devevents-xcode", targets: ["devevents-xcode"])
    ],
    targets: [
        .target(name: "DevEventsCore"),
        .target(
            name: "DevEventsXcode",
            dependencies: ["DevEventsCore"],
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
            dependencies: ["DevEventsXcode", "DevEventsCore"]
        ),
    ]
)
