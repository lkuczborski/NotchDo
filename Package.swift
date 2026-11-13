// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "NotchDo",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "NotchDo", targets: ["NotchDo"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")
    ],
    targets: [
        .executableTarget(
            name: "NotchDo",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/NotchDo",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("EventKit"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "NotchDoTests",
            dependencies: ["NotchDo"],
            path: "Tests/NotchDoTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
