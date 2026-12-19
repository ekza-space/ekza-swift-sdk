import EkzaAvatars
import Foundation
import XCTest

final class AvatarAssetLoaderTests: XCTestCase {
    func testModelIsVerifiedBeforeUseAndRemovedAfterwards() async throws {
        let data = Data("model".utf8)
        let digest = AvatarAssetIntegrity.sha256(of: data)
        let url = URL(string: "https://example.org/character.usdz")!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let loader = AvatarAssetLoader { requested in
            let file = dir.appendingPathComponent(UUID().uuidString)
            try data.write(to: file)
            return (file, HTTPURLResponse(url: requested, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let verified = try await loader.withModelFile(from: url, bytes: 5, sha256: digest) {
            try Data(contentsOf: $0)
        }
        XCTAssertEqual(data, verified)
        for (count, hash, failure) in [(Int64(5), String(repeating: "b", count: 64), AvatarAssetLoader.Failure.checksum(digest)),
                                       (6, digest, .size(5))] {
            do {
                try await loader.withModelFile(from: url, bytes: count, sha256: hash) { _ in XCTFail("Invalid model") }
                XCTFail("Expected rejection")
            } catch { XCTAssertEqual(error as? AvatarAssetLoader.Failure, failure) }
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }

    func testLocalResolverExceptionDoesNotFollowOtherOrigins() async throws {
        let loader = AvatarAssetLoader(developmentOrigin: URL(string: "http://localhost:8000")) { _ in
            XCTFail("No transfer is allowed")
            throw URLError(.badURL)
        }
        for value in ["file:///tmp/example", "http://localhost:8001/model", "http://other.test/model"] {
            do {
                try await loader.withModelFile(from: URL(string: value)!, bytes: 1,
                                               sha256: String(repeating: "a", count: 64)) { _ in }
                XCTFail("Expected rejection")
            } catch { XCTAssertEqual(error as? AvatarAssetLoader.Failure, .invalidURL) }
        }
    }
}
