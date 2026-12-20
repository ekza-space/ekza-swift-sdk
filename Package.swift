// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "EkzaSwiftSDK",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "EkzaAvatars", targets: ["EkzaAvatars"]),
        .library(name: "EkzaMotion", targets: ["EkzaMotion"]),
        .library(name: "EkzaSpace", targets: ["EkzaSpace"])
    ],
    targets: [
        .target(name: "EkzaAvatars", resources: [.process("Resources")]),
        .target(name: "EkzaMotion"),
        .target(name: "EkzaSpace"),
        .testTarget(name: "EkzaAvatarsTests", dependencies: ["EkzaAvatars"]),
        .testTarget(name: "EkzaMotionTests", dependencies: ["EkzaMotion"]),
        .testTarget(name: "EkzaSpaceTests", dependencies: ["EkzaSpace"])
    ]
)
