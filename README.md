# Ekza Swift SDK

Animate a rigged character from an ARKit body pose, build a 3D set, or download a verified avatar. Each library works on its own. Motion processing and scene construction run locally.

| Product | Start here | What you get |
| --- | --- | --- |
| `EkzaMotion` | [Drive an avatar](#drive-an-avatar) | Pose smoothing, joint mapping, limb proportions, foot stabilization and performer selection |
| `EkzaSpace` | [Build a set](#build-a-set) | Forest, city and loft geometry, static room import and RealityKit meshes |
| `EkzaAvatars` | [Browse community avatars](#community-avatars) | 459 credited models, project support, signed Registry access and verified USDZ downloads |

Swift 5.9 or later · iOS 17+ · macOS 14+ · No third-party dependencies

## Install

In Xcode, choose **File → Add Package Dependencies** and paste the repository URL.

```text
https://github.com/ekza-space/ekza-swift-sdk.git
```

Select **Exact Version** and enter `0.3.0`. Add the products you need to your app target. For a Swift package, add the following entries to your existing `Package.swift`.

```swift
dependencies: [
    .package(url: "https://github.com/ekza-space/ekza-swift-sdk.git", exact: "0.3.0")
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "EkzaMotion", package: "ekza-swift-sdk"),
        .product(name: "EkzaSpace", package: "ekza-swift-sdk"),
        .product(name: "EkzaAvatars", package: "ekza-swift-sdk")
    ])
]
```

Replace `MyApp` with your target name. Set the package platform to `.iOS(.v17)` or `.macOS(.v14)` as appropriate.

## Run the sample on a Mac

The [Quickstart](Examples/Quickstart/Sources/Quickstart/Quickstart.swift) executable uses all three public modules. The first run uses a synthetic pose and local geometry. The second imports the included Orbit room. The third fetches Orbit, a public avatar and its preview over HTTPS.

```sh
git clone https://github.com/ekza-space/ekza-swift-sdk.git
cd ekza-swift-sdk
swift run --package-path Examples/Quickstart Quickstart
swift run --package-path Examples/Quickstart Quickstart --room Examples/Orbit.json
swift run --package-path Examples/Quickstart Quickstart --orbit --download
```

The sample maps an arm with a 0.6 m offset onto a rig with a 0.2 m offset. Expect `Authored arm length: 0.2 m`. The Orbit file produces nine parts including the floor.

## Drive an avatar

On iOS, use an iPhone where `ARBodyTrackingConfiguration.isSupported` is true and set `NSCameraUsageDescription` in the app's Info.plist. Your app owns the camera session and selects the performer. The SDK consumes body anchors from that session.

Load an ARKit-compatible RealityKit `BodyTrackedEntity` in its rest pose. Attach it to a stationary world anchor at the origin. Create one driver per entity and keep it between frames. Call `update` on the main actor with the selected body's anchor and the corresponding frame timestamp in seconds.

```swift
import ARKit
import EkzaMotion
import RealityKit

@MainActor
final class Performer {
    let entity: BodyTrackedEntity
    private var driver: AvatarMotionDriver

    init?(_ entity: BodyTrackedEntity) {
        guard let driver = AvatarMotionDriver(entity: entity, fit: .authored,
                                              profile: .balanced) else { return nil }
        self.entity = entity
        self.driver = driver
    }

    func update(body: ARBodyAnchor?, time: TimeInterval) {
        guard let body else {
            driver.reset()
            entity.isEnabled = false
            return
        }
        guard let pose = driver.update(body, timestamp: time) else {
            entity.isEnabled = false
            return
        }
        entity.transform = pose.root
        entity.jointTransforms = pose.jointLocalTransforms
        entity.isEnabled = true
    }
}
```

- `.authored` keeps the character's bone lengths. Use `.arkitSkeleton` for rigs designed around ARKit's neutral bone offsets.
- Try `.responsive` for fast gestures and `.steady` for small movements. An incompatible rig returns `nil` during driver initialization. Joint leaf names must match the source skeleton and be unique.
- For recorded data or macOS, use the [matrix-based initializer](Sources/EkzaMotion/AvatarMotionDriver.swift). Supply parent-relative matrices in source order. The output is in the character's joint order.
- When multiple people appear, select the intended body before submitting poses. [PersonVisionTracker](Sources/EkzaMotion/PersonLock.swift) works with portrait rear-camera buffers and normalized Vision coordinates. It estimates a rectangle and cannot guarantee identity through an occlusion. Live ARKit body tracking requires a compatible device.

## Build a set

```swift
import EkzaSpace
import RealityKit

@MainActor
func addForest(to anchor: AnchorEntity) throws {
    if let model = try LocationGeometry(MirrorLocation.forest.set).realityKitModel() {
        anchor.addChild(model)
    }
}
```

Other options are `.city`, `.loft` and `.green`. Green supplies a background color only. Read `set.sky` as sRGB `0xRRGGBB` and configure your own background. On iOS, `sceneKitNode()` builds a SceneKit node from the same geometry.

To download the example set, call `let room = try await EkzaRoomLocation.orbit(cacheDirectory: cache)` with a writable directory URL. The SDK fetches [Orbit.json](Examples/Orbit.json) from GitHub and verifies the pinned SHA-256 digest. Subsequent calls can reuse the verified file offline while it remains cached.

Use `try await EkzaRoomLocation.load(from: url, sha256: digest, cacheDirectory: cache)` for your own HTTPS room. Supply a trusted lowercase SHA-256 hex digest and a direct URL without redirects. For a local file, use `try await EkzaRoomLocation.load(from: fileURL)`.

For custom sets, pass the bytes of [Orbit.json](Examples/Orbit.json) to `try EkzaRoomLocation.decode(data)`, then use the resulting `room.set`. Rooms use metres and radians with the performer at the origin and the camera on the positive Z side. The decoder accepts up to 200 static objects and 256 KiB of JSON. It rejects executable experiences, external resources and unsupported fields.

## Community avatars

[![EYEWizard by Polygonal-Mind in the Ekza integration gallery](Documentation/gallery.png)](https://hub.ekza.io/library/integrations/)

[Interactive gallery](https://hub.ekza.io/library/integrations/) · [GitHub Pages](https://ekza-space.github.io/ekza-swift-sdk/) · [Project list](Documentation/Gallery.md) · [Browse all credits and source links](Documentation/CREDITS.csv) · [View the snapshot](Sources/EkzaAvatars/Resources/community.json)

The package includes a metadata snapshot of 459 CC0 avatars from [Open Source Avatars](https://www.opensourceavatars.com/). Browse it offline without signing in. The SDK downloads the selected preview or USDZ from the Ekza IPFS gateway or Registry and checks its SHA-256 digest. Model downloads also require an exact byte count.

| Project | Evidence in this release |
| --- | --- |
| Ekza Mirror | All 459 iOS renditions passed a 91-joint loader check. Availability in the app depends on its version. |
| OMOBA | 15 matching source avatars in client assets and one [Studio approval for EYEWizard](https://registry.ekza.io/v2/avatars?project=omoba). The game uses separate renditions. |

```swift
import EkzaAvatars
import Foundation

func wizard() async throws -> Data? {
    let catalog = try CommunityCatalog()
    let supported = catalog.avatars(in: .omoba)
    guard let avatar = supported.first(where: { $0.integration(in: .omoba) == .approved })
    else { return nil }
    print(avatar.name, avatar.author, avatar.license)
    return try await catalog.withModelFile(for: avatar) { url in
        try Data(contentsOf: url)
    }
}
```

Use the stable avatar ID for selection. Some display names repeat. Call `try await catalog.thumbnail(for: avatar)` for its verified preview. For offline reuse, copy the USDZ inside the callback to a directory with the filename `<sha256>.usdz`. Pass that directory to `withModelFile(for:in:use:)` on the next launch to verify and read the local copy.

Try the example on macOS from the repository root.

```sh
swift run --package-path Examples/Quickstart Quickstart --avatar 7fae2311-cd77-43cb-a925-7558375cdc10
```

## Fetch a model

The signed Registry feed is independent of the community snapshot. Use this API for the publisher’s current signed selection.

```swift
import EkzaAvatars
import Foundation

func firstModel() async throws -> Data? {
    let catalog = try await AvatarCatalog.fetch()
    guard let avatar = catalog.avatars.first else { return nil }
    return try await catalog.model(for: avatar)
}
```

Use `try await catalog.thumbnail(for: avatar)` to verify and load its preview. If you already have a trusted model URL, size and digest, use `try await AvatarAssetLoader().withModelFile(from: url, bytes: size, sha256: digest) { file in ... }` to avoid reading a full model into memory. Copy the file to your app's storage inside the closure. The SDK removes the temporary file when the closure returns or throws.

This Registry feed uses an Ed25519 signature and each model is checked against its expected size and SHA-256 digest. The caller owns storage. For an offline catalog, save `AvatarCatalog.signedData()` using `try await`, then load it through `try AvatarCatalog(signed: data)`. Retain the highest accepted revision to avoid rolling back to an older signed list.

## Develop

Run `swift test` on macOS. Tests use local inputs and the public API. Live camera tracking, occlusion and retargeting on a real rig also need testing on an iPhone. For a local checkout, replace the remote dependency in your consumer with `.package(name: "ekza-swift-sdk", path: "../ekza-swift-sdk")`.

This code originated in Ekza Mirror. See [NOTICE](NOTICE) for provenance. The [Apache 2.0 license](LICENSE) covers the SDK code and included examples. Downloaded characters and third-party content retain their own terms. No redistribution rights to downloaded models are granted by this repository.
