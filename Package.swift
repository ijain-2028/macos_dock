// swift-tools-version: 6.2
// The swift-tools-version line above is required: it tells SwiftPM which manifest API to use.
// 6.2 is needed for the `.macOS(.v26)` platform (Liquid Glass APIs ship in macOS 26).

import PackageDescription

let package = Package(
    name: "GlassDock",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "GlassDock", targets: ["GlassDock"]),
        .library(name: "DockCore", targets: ["DockCore"]),
    ],
    targets: [
        // Pure Swift + Foundation. No AppKit, so it also builds (and tests) on Linux.
        // Holds the config schema, validation, migration, merging and the Agent Kit generator.
        .target(
            name: "DockCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // The macOS app itself: the dock window, system integration, settings UI.
        .executableTarget(
            name: "GlassDock",
            dependencies: ["DockCore"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("IOKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .testTarget(
            name: "DockCoreTests",
            dependencies: ["DockCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
