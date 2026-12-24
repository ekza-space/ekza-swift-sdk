import Foundation
import XCTest
@testable import EkzaAvatars

final class CommunityCatalogTests: XCTestCase {
    func testGalleryAndProjectEvidence() throws {
        let catalog = try CommunityCatalog()
        XCTAssertEqual(catalog.avatars.count, 386)
        XCTAssertEqual(catalog.avatars(in: .mirror).count, 386)
        XCTAssertEqual(catalog.avatars(in: .omoba).count, 15)
        XCTAssertEqual(catalog.avatars.filter { $0.integration(in: .omoba) == .bundled }.count, 14)
        XCTAssertFalse(catalog.avatars.contains { ["Devil", "LilRam", "YetiDude", "DreamEater"].contains($0.name) })
        let wizard = try XCTUnwrap(catalog.avatars.first { $0.name == "EYEWizard" })
        XCTAssertEqual(wizard.integration(in: .omoba), .approved)
        XCTAssertEqual(wizard.author, "Polygonal-Mind")
        XCTAssertTrue(catalog.avatars.allSatisfy { !$0.author.isEmpty })
        XCTAssertEqual(catalog.avatars.filter { $0.modelURL.host == "ekza.mypinata.cloud" }.count, 298)
        XCTAssertEqual(Set(catalog.avatars.map(\.sourceSHA256)).count, 386)
    }

    func testRejectsUnreviewedOrAlteredLocalFile() async throws {
        let catalog = try CommunityCatalog()
        let avatar = try XCTUnwrap(catalog.avatars.min { $0.bytes < $1.bytes })
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(count: Int(avatar.bytes)).write(to: file.appendingPathComponent(avatar.sha256 + ".usdz"))
        do {
            _ = try await catalog.withModelFile(for: avatar, in: file) { _ in XCTFail("invalid file accepted") }
            XCTFail("expected checksum error")
        } catch AvatarAssetLoader.Failure.checksum { }
    }

    func testRejectsMissingAuthorDuplicateIDAndForeignURL() throws {
        let catalog = try CommunityCatalog()
        let row = try XCTUnwrap(catalog.avatars.first)
        let good: [String: Any] = [
            "name": row.name, "author": row.author, "id": row.id, "license": row.license,
            "collection": row.collection, "modelURL": row.modelURL.absoluteString,
            "thumbnailURL": row.thumbnailURL.absoluteString, "bytes": row.bytes,
            "sha256": row.sha256, "thumbnailSHA256": row.thumbnailSHA256, "sourceSHA256": row.sourceSHA256
        ]
        func parse(_ rows: [[String: Any]]) throws -> CommunityCatalog {
            try CommunityCatalog(data: JSONSerialization.data(withJSONObject: rows))
        }
        XCTAssertNoThrow(try parse([good]))
        XCTAssertThrowsError(try parse([good, good]))
        for (field, value) in [
            ("author", "  "), ("modelURL", "https://example.org/model.usdz"),
            ("license", "unknown"), ("thumbnailURL", "file:///invalid.png"), ("omoba", "verified")
        ] {
            var bad = good
            bad[field] = value
            XCTAssertThrowsError(try parse([bad]), field)
        }
    }

    func testLiveCommunitySources() async throws {
        guard ProcessInfo.processInfo.environment["EKZA_COMMUNITY_LIVE"] == "1" else {
            throw XCTSkip("Set EKZA_COMMUNITY_LIVE=1 to test the public Registry and IPFS gateway")
        }
        let catalog = try CommunityCatalog()
        for name in ["Mint", "EYEWizard", "Rabbit"] {
            let row = try XCTUnwrap(catalog.avatars.first { $0.name == name })
            let preview = try await catalog.thumbnail(for: row)
            XCTAssertFalse(preview.isEmpty)
            let temporaryURL = try await catalog.withModelFile(for: row) { file in
                XCTAssertEqual(try AvatarAssetIntegrity.sha256(ofFileAt: file), row.sha256)
                return file
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: temporaryURL.path))
        }
    }

    func testFullReleasePack() async throws {
        guard let folder = ProcessInfo.processInfo.environment["EKZA_AVATAR_PACK"] else {
            throw XCTSkip("Set EKZA_AVATAR_PACK to the extracted USDZ directory")
        }
        let catalog = try CommunityCatalog()
        for avatar in catalog.avatars {
            try await catalog.withModelFile(for: avatar, in: URL(fileURLWithPath: folder)) { file in
                XCTAssertEqual(file.pathExtension, "usdz")
            }
        }
    }
}
