// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FlickKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v26), .tvOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "FlickCore", targets: ["FlickCore"]),
        .library(name: "FlickNet", targets: ["FlickNet"]),
        .library(name: "FlickStorage", targets: ["FlickStorage"]),
        .library(name: "FlickProviders", targets: ["FlickProviders"]),
        .library(name: "FlickCatalog", targets: ["FlickCatalog"]),
        .library(name: "FlickUI", targets: ["FlickUI"]),
        .library(name: "FlickPlayer", targets: ["FlickPlayer"]),
        .library(name: "FlickPlayback", targets: ["FlickPlayback"]),
        .library(name: "FlickCapabilities", targets: ["FlickCapabilities"]),
        .library(name: "FlickServer", targets: ["FlickServer"]),
        // Foundation only: the Top Shelf extension links this and nothing else (§3.7).
        .library(name: "FlickShelf", targets: ["FlickShelf"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0"),
        // LGPL variant only: product "MPVKit", never its GPL twin. Pre-release tag, hence `exact:` (D20).
        .package(url: "https://github.com/mpvkit/MPVKit", exact: "1.1.0-n9.0.2"),
        // Argon2id for profile PINs (ISC), D1. Pinned exactly like MPVKit.
        .package(url: "https://github.com/jedisct1/swift-sodium", exact: "0.11.0"),
    ],
    targets: [
        .target(name: "FlickTestSupport", dependencies: ["FlickCore", "FlickNet", "FlickServer"], path: "Sources/FlickTestSupport"),
        .target(name: "FlickCore", dependencies: []),
        .testTarget(name: "FlickCoreTests", dependencies: ["FlickCore", "FlickTestSupport"]),
        .target(name: "FlickNet", dependencies: ["FlickCore"]),
        .testTarget(name: "FlickNetTests", dependencies: ["FlickNet", "FlickTestSupport"]),
        .target(name: "FlickStorage", dependencies: ["FlickCore", "FlickNet", .product(name: "GRDB", package: "GRDB.swift"), .product(name: "Sodium", package: "swift-sodium")]),
        .testTarget(name: "FlickStorageTests", dependencies: ["FlickStorage", "FlickCore", "FlickTestSupport"]),
        .target(name: "FlickProviders", dependencies: ["FlickCore", "FlickNet", "FlickStorage"]),
        .testTarget(name: "FlickProvidersTests", dependencies: ["FlickProviders", "FlickCore", "FlickNet", "FlickTestSupport"], resources: [.copy("Fixtures")]),
        .target(name: "FlickCatalog", dependencies: ["FlickCore", "FlickNet", "FlickStorage", "FlickProviders"]),
        .testTarget(name: "FlickCatalogTests", dependencies: ["FlickCatalog", "FlickCore", "FlickNet", "FlickStorage", "FlickProviders", "FlickTestSupport"]),
        .target(name: "FlickUI", dependencies: ["FlickCatalog", "FlickPlayback", "FlickPlayer", "FlickCapabilities", "FlickServer", "FlickShelf"], resources: [.process("Resources/Localizable.xcstrings"), .copy("Resources/Licenses"), .copy("Resources/Fonts"), .copy("Resources/Certificates")]),
        .testTarget(name: "FlickUITests", dependencies: ["FlickUI", "FlickCore", "FlickNet", "FlickStorage", "FlickCatalog", "FlickPlayer", "FlickPlayback", "FlickCapabilities", "FlickServer", "FlickShelf", "FlickTestSupport"]),
        .target(name: "FlickPlayer", dependencies: ["FlickCore", "FlickNet", "FlickPlayback", "FlickCapabilities", "FlickCatalog", .product(name: "MPVKit", package: "MPVKit")]),
        .testTarget(name: "FlickPlayerTests", dependencies: ["FlickPlayer", "FlickCore", "FlickCapabilities", "FlickPlayback", "FlickCatalog", "FlickStorage", "FlickTestSupport"]),
        .target(name: "FlickPlayback", dependencies: ["FlickCore"]),
        .testTarget(name: "FlickPlaybackTests", dependencies: ["FlickPlayback", "FlickCore"]),
        .target(name: "FlickCapabilities", dependencies: ["FlickCore"]),
        .testTarget(name: "FlickCapabilitiesTests", dependencies: ["FlickCapabilities", "FlickCore"]),
        .target(name: "FlickServer", dependencies: ["FlickCore", "FlickNet", "FlickStorage"]),
        .testTarget(name: "FlickServerTests", dependencies: ["FlickServer", "FlickCore", "FlickNet", "FlickStorage", "FlickTestSupport"]),
        .target(name: "FlickShelf", dependencies: []),
        .testTarget(name: "FlickShelfTests", dependencies: ["FlickShelf"]),
    ],
    swiftLanguageModes: [.v6]
)
