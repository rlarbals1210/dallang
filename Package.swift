// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Dallang",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/ejbills/mediaremote-adapter.git",
                 // Fixed on purpose: read the changes before moving to a newer one.
                 revision: "cf30c4f1af29b5829d859f088f8dbdf12611a046"),
    ],
    targets: [
        .executableTarget(
            name: "Dallang",
            dependencies: [
                .product(name: "MediaRemoteAdapter", package: "mediaremote-adapter"),
            ],
            path: "Sources/Dallang",
            resources: [
                .copy("Resources/Adapters")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
