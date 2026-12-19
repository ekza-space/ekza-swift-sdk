import CryptoKit
import Foundation

extension EkzaRoomLocation {
    /// Load a bounded, static JSON room from Files or HTTPS. Network rooms
    /// require a trusted digest. Only verified, decodable bytes enter the cache.
    public static func load(from url: URL, sha256: String? = nil,
                            cacheDirectory: URL? = nil, session: URLSession = .shared) async throws -> Self {
        try Task.checkCancellation()
        if url.isFileURL {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try checked(readFile(url), sha256: sha256)
        }
        guard url.scheme == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, let sha256, sha256.utf8.count == 64,
              sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw Failure.unsupported }
        let cache = cacheDirectory?.appendingPathComponent(sha256 + ".json")
        if let cache, let room = try? checked(readFile(cache), sha256: sha256) { return room }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        let (stream, response) = try await session.bytes(for: request, delegate: RoomRedirectPolicy())
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == url
        else { throw URLError(.badServerResponse) }
        guard response.expectedContentLength <= maximumBytes else { throw Failure.tooLarge }
        var data = Data()
        for try await byte in stream {
            guard data.count < maximumBytes else { throw Failure.tooLarge }
            data.append(byte)
        }
        try Task.checkCancellation()
        let room = try checked(data, sha256: sha256)
        if let cache {
            try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: cache, options: .atomic)
        }
        return room
    }

    private static func readFile(_ url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try file.read(upToCount: maximumBytes + 1) ?? Data()
    }

    private static func checked(_ data: Data, sha256: String?) throws -> Self {
        guard data.count <= maximumBytes else { throw Failure.tooLarge }
        if let sha256, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() != sha256 {
            throw Failure.invalid
        }
        return try decode(data)
    }

    /// A pinned room published with this SDK. A subsequent load can work offline.
    public static func orbit(cacheDirectory: URL? = nil) async throws -> Self {
        try await load(
            from: URL(string: "https://raw.githubusercontent.com/ekza-space/ekza-swift-sdk/0.1.0/Examples/Orbit.json")!,
            sha256: "c5b212ff645dd39a55a5cfb1c6b2b1caf6a042e3e7f744448fc4ba5b9259c1d6",
            cacheDirectory: cacheDirectory
        )
    }
}

private final class RoomRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
