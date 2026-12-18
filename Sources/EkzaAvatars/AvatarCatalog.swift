import Foundation
import CryptoKit

/// Verified public entries from the Ekza free collection. Retain the highest
/// accepted revision when persisting catalogs across launches.
public struct AvatarCatalog: Sendable {
    private static let limit = 128 * 1024
    private static let key = Data(base64Encoded: "7+36D2nSKyvOB4U7SGHWVeKNnDar7C2CDbtOvE8KA/0=")!
    public let revision: Int
    public let avatars: [Avatar]

    private struct Envelope: Decodable { let payload, signature: Data }
    private struct Payload: Decodable {
        let schema: String
        let revision: Int
        let entries: [Avatar]
    }
    public struct Avatar: Decodable, Sendable, Equatable, Identifiable {
        public let slug, name, sha256, thumbnailSHA256: String
        public let bytes: Int64
        public var id: String { "ekza:free:\(slug)" }
        public var modelPath: String { "v1/mirror/free/\(sha256).usdz" }
        public var thumbnailPath: String { "v1/mirror/free/\(thumbnailSHA256).png" }
    }

    public enum Invalid: Error { case response, signature, contents, integrity }

    /// Only the Ekza signing key is trusted. A mirror can serve bytes but cannot add assets.
    public init(signed data: Data, reservedSlugs: Set<String> = [], reservedHashes: Set<String> = []) throws {
        guard data.count <= Self.limit else { throw Invalid.response }
        let decoder = JSONDecoder()
        let envelope = try decoder.decode(Envelope.self, from: data)
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: Self.key)
        guard key.isValidSignature(envelope.signature, for: envelope.payload) else { throw Invalid.signature }
        let payload = try decoder.decode(Payload.self, from: envelope.payload)
        guard payload.schema == "ekza-mirror-free-v1", payload.revision > 0,
              payload.entries.count <= 200 else { throw Invalid.contents }
        var slugs = reservedSlugs
        var hashes = reservedHashes
        revision = payload.revision
        for row in payload.entries {
            guard row.slug.wholeMatch(of: try Regex("[a-z0-9][a-z0-9-]{0,47}")) != nil,
                  slugs.insert(row.slug).inserted,
                  !row.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  row.name.utf8.count <= 96, row.name.rangeOfCharacter(from: .controlCharacters) == nil,
                  AvatarAssetIntegrity.isValidSHA256(row.sha256), hashes.insert(row.sha256).inserted,
                  AvatarAssetIntegrity.isValidSHA256(row.thumbnailSHA256),
                  (1...50_000_000).contains(row.bytes) else { throw Invalid.contents }
        }
        avatars = payload.entries
    }

    public static func fetch() async throws -> Self {
        try await Self(signed: signedData())
    }

    /// Load a signed envelope for offline storage or further filtering.
    public static func signedData(from url: URL = registry.appendingPathComponent("v1/mirror/free/catalog.json")) async throws -> Data {
        try await download(url, limit: limit)
    }

    public static let registry = URL(string: "https://registry.ekza.io")!

    /// Fetch a verified USDZ. No camera, account or app-specific configuration is needed.
    public func model(for avatar: Avatar) async throws -> Data {
        guard avatars.contains(avatar) else { throw Invalid.contents }
        let data = try await Self.download(Self.registry.appendingPathComponent(avatar.modelPath),
                                           limit: Int(avatar.bytes))
        guard data.count == avatar.bytes, AvatarAssetIntegrity.sha256(of: data) == avatar.sha256
        else { throw Invalid.integrity }
        return data
    }

    private static func download(_ url: URL, limit: Int) async throws -> Data {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.url == url, response.expectedContentLength <= limit else { throw Invalid.response }
        var data = Data()
        data.reserveCapacity(max(0, Int(response.expectedContentLength)))
        for try await byte in bytes {
            guard data.count < limit else { throw Invalid.response }
            data.append(byte)
        }
        return data
    }
}
