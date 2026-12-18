// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Quickstart",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(name: "ekza-swift-sdk", path: "../..")
    ],
    targets: [
        .executableTarget(name: "Quickstart", dependencies: [
            .product(name: "EkzaAvatars", package: "ekza-swift-sdk"),
            .product(name: "EkzaMotion", package: "ekza-swift-sdk"),
            .product(name: "EkzaSpace", package: "ekza-swift-sdk")
        ])
    ]
)
