// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Caffeinated",
    platforms: [
        .macOS(.v14) // MenuBarExtra needs 13+, @Observable needs 14+
    ],
    dependencies: [
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", from: "2.0.0"),
    ],
    targets: [
        // Pure, dependency-free decision logic — unit tested below.
        .target(name: "CaffeinatedKit"),

        // The macOS app (menu bar UI + system integration).
        .executableTarget(
            name: "Caffeinated",
            dependencies: [
                "CaffeinatedKit",
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"),
            ]
        ),

        // Unit tests for the pure logic.
        .testTarget(
            name: "CaffeinatedKitTests",
            dependencies: ["CaffeinatedKit"]
        ),
    ]
)
