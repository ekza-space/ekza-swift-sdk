import EkzaAvatars
import EkzaMotion
import EkzaSpace
import Foundation
import RealityKit
import simd

@main
struct Quickstart {
    enum Failure: Error { case incompatibleRig, emptyCatalog }

    static func main() async throws {
        // Supply two poses from different-sized rigs. Only the model's
        // original arm length should survive mapping in authored mode.
        let names = ["root", "hips", "arm"]
        let rest = Transform(translation: [0.2, 0, 0])
        let tracked = Transform(translation: [0.6, 0, 0])
        guard var driver = AvatarMotionDriver(
            targetNames: names, rest: [.identity, .identity, rest],
            sourceNames: names, sourceParents: [-1, 0, 1]
        ), let result = driver.update(
            identifier: UUID(), timestamp: 1, root: matrix_identity_float4x4,
            joints: [matrix_identity_float4x4, matrix_identity_float4x4, tracked.matrix]
        ) else { throw Failure.incompatibleRig }
        let length = simd_length(result.jointLocalTransforms[2].translation)
        print("Authored arm length: \(length) m")

        let room: MirrorSet
        if let index = CommandLine.arguments.firstIndex(of: "--room") {
            guard CommandLine.arguments.indices.contains(index + 1) else { throw EkzaRoomLocation.Failure.invalid }
            let file = URL(fileURLWithPath: CommandLine.arguments[index + 1])
            room = try await EkzaRoomLocation.load(from: file).set
        } else if CommandLine.arguments.contains("--orbit") {
            room = try await EkzaRoomLocation.orbit().set
        } else {
            room = MirrorLocation.forest.set
        }
        let mesh = LocationGeometry(room)
        print("Room: \(room.parts.count) parts, \(mesh.indices.count / 3) triangles")

        let community = try CommunityCatalog()
        let games = community.avatars(in: .omoba)
        print("\(community.avatars.count) community avatars · \(games.count) with OMOBA support")
        if let flag = CommandLine.arguments.firstIndex(of: "--avatar") {
            guard CommandLine.arguments.indices.contains(flag + 1),
                  let entry = community.avatars.first(where: { $0.id == CommandLine.arguments[flag + 1] })
            else { throw Failure.emptyCatalog }
            let preview = try await community.thumbnail(for: entry)
            print("\(entry.name) by \(entry.author) · \(entry.license) · \(preview.count) preview bytes")
            try await community.withModelFile(for: entry) { _ in
                print("Verified \(entry.bytes) USDZ bytes · \(entry.sha256)")
            }
            return
        }
        guard CommandLine.arguments.contains("--download") else { return }
        let catalog = try await AvatarCatalog.fetch()
        guard let avatar = catalog.avatars.first else { throw Failure.emptyCatalog }
        let preview = try await catalog.thumbnail(for: avatar)
        print("Verified \(avatar.name) preview (\(preview.count) bytes)")
        let data = try await catalog.model(for: avatar)
        print("Verified \(avatar.name) USDZ (\(data.count) bytes)")
    }
}
