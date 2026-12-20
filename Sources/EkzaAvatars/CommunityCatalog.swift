import Foundation

/// A reviewed snapshot of the community gallery. Reading metadata is offline.
/// Project associations describe the source avatar, not interchangeable rig formats.
public struct CommunityCatalog: Sendable {
    public enum Project: String, Codable, Sendable {
        case mirror = "ekza-mirror"
        case omoba
    }

    public enum Integration: String, Codable, Sendable {
        /// The iOS rendition passed the 91-joint RealityKit loader check.
        case verified
        /// The project ships its own rendition of this source in its client assets.
        case bundled
        /// The project approved this source through Ekza Studio.
        case approved
    }

    public struct Avatar: Decodable, Sendable, Identifiable, Equatable {
        public let id, name, author, license, collection: String
        public let sourceSHA256, sha256, thumbnailSHA256: String
        public let bytes: Int64
        public let thumbnailURL, modelURL: URL
        fileprivate let omoba: Integration?

        public func integration(in project: Project) -> Integration? {
            switch project {
            case .mirror: return .verified
            case .omoba: return omoba
            }
        }
    }

    public enum Failure: Error { case missingResource, invalidCatalog, unknownAvatar }

    public let avatars: [Avatar]

    public init() throws {
        guard let url = Bundle.module.url(forResource: "community", withExtension: "json") else {
            throw Failure.missingResource
        }
        try self.init(data: Data(contentsOf: url))
    }

    // Only the resource shipped in this package is trusted, never an external manifest.
    internal init(data: Data) throws {
        let rows = try JSONDecoder().decode([Avatar].self, from: data)
        var ids = Set<String>(), hashes = Set<String>()
        guard !rows.isEmpty else { throw Failure.invalidCatalog }
        let ipfs = "https://ekza[.]mypinata[.]cloud/ipfs/Qm[1-9A-HJ-NP-Za-km-z]{44}"
        let preview = try Regex(ipfs)
        let model = try Regex("(?:\(ipfs)|https://registry[.]ekza[.]io/(?:library/usdz/b[a-z2-7]+|v1/assets/[a-f0-9]{64}[.]usdz))")
        for row in rows {
            guard [row.id, row.name, row.author, row.collection].allSatisfy({
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                    $0.rangeOfCharacter(from: .controlCharacters) == nil
            }), row.license == "CC0", ids.insert(row.id).inserted, hashes.insert(row.sha256).inserted,
            [row.sha256, row.sourceSHA256, row.thumbnailSHA256].allSatisfy(AvatarAssetIntegrity.isValidSHA256),
            (1...AvatarAssetLoader.maximumModelBytes).contains(row.bytes),
            row.modelURL.absoluteString.wholeMatch(of: model) != nil,
            row.thumbnailURL.absoluteString.wholeMatch(of: preview) != nil,
            row.omoba != .verified else {
                throw Failure.invalidCatalog
            }
        }
        avatars = rows
    }

    public func avatars(in project: Project) -> [Avatar] {
        avatars.filter { $0.integration(in: project) != nil }
    }

    public func thumbnail(for avatar: Avatar) async throws -> Data {
        guard avatars.contains(avatar) else { throw Failure.unknownAvatar }
        return try await AvatarAssetLoader().thumbnail(from: avatar.thumbnailURL, sha256: avatar.thumbnailSHA256)
    }

    /// Use the verified USDZ during the callback. Copy it to keep a persistent file.
    /// For offline access, supply a directory containing files named <sha256>.usdz.
    public func withModelFile<Result: Sendable>(
        for avatar: Avatar, in directory: URL? = nil,
        use: @Sendable (URL) async throws -> Result
    ) async throws -> Result {
        guard avatars.contains(avatar) else { throw Failure.unknownAvatar }
        if let directory {
            guard directory.isFileURL else { throw AvatarAssetLoader.Failure.invalidURL }
            let file = directory.appendingPathComponent(avatar.sha256 + ".usdz")
            let size = Int64(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? -1)
            guard size == avatar.bytes else { throw AvatarAssetLoader.Failure.size(size) }
            let actual = try AvatarAssetIntegrity.sha256(ofFileAt: file)
            guard actual == avatar.sha256 else { throw AvatarAssetLoader.Failure.checksum(actual) }
            return try await use(file)
        }
        return try await AvatarAssetLoader().withModelFile(
            from: avatar.modelURL, bytes: avatar.bytes, sha256: avatar.sha256, use: use
        )
    }
}
