import Foundation

/// A model's expected digest and size must come from a trusted catalog.
/// Pass a development origin only for an explicitly configured local resolver.
public struct AvatarAssetLoader: Sendable {
    public enum Failure: Error, Equatable {
        case invalidURL, invalidResponse, invalidDigest, tooLarge
        case status(Int)
        case size(Int64)
        case checksum(String)
    }

    public static let maximumModelBytes: Int64 = 50 * 1024 * 1024
    public static let maximumThumbnailBytes = 10 * 1024 * 1024
    public typealias Download = @Sendable (URL) async throws -> (URL, URLResponse)

    private let session: URLSession
    private let developmentOrigin: URL?
    private let download: Download

    /// A custom download closure must transfer ownership of a disposable file.
    public init(session: URLSession = .shared, developmentOrigin: URL? = nil, download: Download? = nil) {
        self.session = session
        self.developmentOrigin = developmentOrigin
        self.download = download ?? { url in
            try await session.download(from: url, delegate: RejectRedirects())
        }
    }

    private func check(_ url: URL) throws {
        guard let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else {
            throw Failure.invalidURL
        }
        if url.scheme == "https" { return }
        guard url.scheme == "http", let origin = developmentOrigin, origin.scheme == "http",
              host == origin.host, (url.port ?? 80) == (origin.port ?? 80) else { throw Failure.invalidURL }
    }

    /// The verified file is valid only for the duration of the callback.
    /// Copy or install it there to retain the model without buffering it in RAM.
    public func withModelFile<Result: Sendable>(
        from url: URL, bytes: Int64, sha256: String,
        use: @Sendable (URL) async throws -> Result
    ) async throws -> Result {
        try check(url)
        guard (1...Self.maximumModelBytes).contains(bytes) else { throw Failure.tooLarge }
        guard AvatarAssetIntegrity.isValidSHA256(sha256) else { throw Failure.invalidDigest }
        try Task.checkCancellation()
        let (file, response) = try await download(url)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, http.url == url else { throw Failure.invalidResponse }
        guard http.statusCode == 200 else { throw Failure.status(http.statusCode) }
        if http.expectedContentLength >= 0, http.expectedContentLength != bytes {
            throw Failure.size(http.expectedContentLength)
        }
        let size = Int64(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? -1)
        guard size == bytes else { throw Failure.size(size) }
        let actual = try AvatarAssetIntegrity.sha256(ofFileAt: file)
        guard actual == sha256 else { throw Failure.checksum(actual) }
        try Task.checkCancellation()
        return try await use(file)
    }

    /// Fetch a thumbnail. Legacy CID catalogs may omit the digest.
    public func thumbnail(from url: URL, sha256: String? = nil) async throws -> Data {
        if let sha256, !AvatarAssetIntegrity.isValidSHA256(sha256) { throw Failure.invalidDigest }
        let (data, response) = try await read(URLRequest(url: url), limit: Self.maximumThumbnailBytes)
        guard response.statusCode == 200 else { throw Failure.status(response.statusCode) }
        guard !data.isEmpty else { throw Failure.invalidResponse }
        if let sha256 {
            let actual = AvatarAssetIntegrity.sha256(of: data)
            guard actual == sha256 else { throw Failure.checksum(actual) }
        }
        return data
    }

    /// Read a catalog page or resolution response. Keep status and error bytes
    /// for the caller's API-specific handling of 304 and server errors.
    public func catalogResponse(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await read(request, limit: 8 * 1024 * 1024)
    }

    func read(_ request: URLRequest, limit: Int) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, request.httpMethod == "GET" else { throw Failure.invalidURL }
        try check(url)
        let (bytes, response) = try await session.bytes(for: request, delegate: RejectRedirects())
        guard let http = response as? HTTPURLResponse, http.url == url else { throw Failure.invalidResponse }
        guard http.expectedContentLength <= limit else { throw Failure.tooLarge }
        var data = Data()
        data.reserveCapacity(max(0, Int(http.expectedContentLength)))
        for try await byte in bytes {
            guard data.count < limit else { throw Failure.tooLarge }
            data.append(byte)
        }
        try Task.checkCancellation()
        return (data, http)
    }
}

private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
