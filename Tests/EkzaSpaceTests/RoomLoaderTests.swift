import CryptoKit
import EkzaSpace
import Foundation
import XCTest

final class RoomLoaderTests: XCTestCase {
    func testFileAndVerifiedOfflineCache() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = Data(##"{"version":1,"environmentId":"studio-grid","objects":[{"kind":"cube","id":"a","label":"A","position":[0,1,-5],"scale":[1,1,1],"rotation":[0,0,0],"color":"#EEEEEE"}]}"##.utf8)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let cached = dir.appendingPathComponent(digest + ".json")
        try data.write(to: cached)
        let file = try await EkzaRoomLocation.load(from: cached)
        let offline = try await EkzaRoomLocation.load(from: URL(string: "https://offline.invalid/room")!,
                                                       sha256: digest, cacheDirectory: dir)
        XCTAssertEqual(file.set.parts.count, 2)
        XCTAssertEqual(offline.set.parts.count, file.set.parts.count)
        do {
            _ = try await EkzaRoomLocation.load(from: cached, sha256: String(repeating: "0", count: 64))
            XCTFail("Wrong digest accepted")
        } catch EkzaRoomLocation.Failure.invalid {}
        try Data(count: EkzaRoomLocation.maximumBytes + 1).write(to: cached)
        do {
            _ = try await EkzaRoomLocation.load(from: cached)
            XCTFail("Oversized file accepted")
        } catch EkzaRoomLocation.Failure.tooLarge {}
    }

    func testRemoteSourceRequiresDigestAndHTTPS() async {
        for (address, digest) in [("https://example.org/r", ""), ("https://example.org/r", "../x"),
                                  ("http://example.org/r", String(repeating: "a", count: 64))] {
            do {
                _ = try await EkzaRoomLocation.load(from: URL(string: address)!, sha256: digest)
                XCTFail("Invalid source accepted")
            } catch { XCTAssertEqual(error as? EkzaRoomLocation.Failure, .unsupported) }
        }
    }
}
