// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Dallang",
    platforms: [.macOS(.v14)],
    products: [
        // Loaded by /usr/bin/perl, not by Dallang itself (see its README).
        .library(name: "MediaRemoteAdapter", type: .dynamic, targets: ["MediaRemoteAdapter"]),
    ],
    dependencies: [
        // Exact: a new version is taken on purpose, not by chance.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1"),
    ],
    targets: [
        .executableTarget(
            name: "Dallang",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Dallang",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .target(
            name: "MediaRemoteAdapter",
            path: "Sources/MediaRemoteAdapter",
            exclude: ["LICENSE", "README.md", "mediaremote-adapter.pl"],
            cSettings: [
                .headerSearchPath("src"),
                // Asserts would put the builder's folder names into the library.
                .define("NDEBUG"),
                .define("NS_BLOCK_ASSERTIONS"),
            ],
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("AppKit"),
                .linkedFramework("ImageIO"),
                .linkedFramework("UniformTypeIdentifiers"),
            ]
        ),
    ]
)
