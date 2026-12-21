// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Heirloom",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "Heirloom", targets: ["Heirloom"]),
        .executable(name: "HeirloomHost", targets: ["HeirloomHost"]),
    ],
    dependencies: [
        // Self-update: signed updates from the project's GitHub releases.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0"),
    ],
    targets: [
        // Scanning a volume and holding the result: no UI, no AppKit.
        .target(name: "ScanCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        // Geometry of the two map views (bubbles, flow): pure functions over sizes.
        .target(name: "MapLayout", swiftSettings: [.swiftLanguageMode(.v5)]),
        // Where the home host lives on disk and how its service is started: no UI.
        .target(name: "HostCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        // The login agent inside the app: copies the host out of the bundle and runs it.
        .executableTarget(name: "HeirloomHost", dependencies: ["HostCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        // The app.
        .executableTarget(
            name: "Heirloom",
            dependencies: ["ScanCore", "MapLayout", "HostCore", .product(name: "Sparkle", package: "Sparkle")],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "ScanCoreTests", dependencies: ["ScanCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "MapLayoutTests", dependencies: ["MapLayout"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "HostCoreTests", dependencies: ["HostCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "HeirloomTests", dependencies: ["Heirloom", "ScanCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
