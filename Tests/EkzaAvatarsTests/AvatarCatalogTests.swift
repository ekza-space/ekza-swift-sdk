import EkzaAvatars
import XCTest

final class AvatarCatalogTests: XCTestCase {
    private var juneCatalog: Data {
        Data(#"{"payload":"eyJlbnRyaWVzIjpbeyJieXRlcyI6MzU2NjYzOCwibmFtZSI6Ikp1bmUiLCJzaGEyNTYiOiI3M2ZkNGRhMGFlMTc3YmQ2YTEyMmI1MjBmZTQ0MzA1ZjEwNGViNDVjYzZiZmY5ZjA5Y2JhZGRjZTIxMDZlODljIiwic2x1ZyI6Imp1bmUiLCJ0aHVtYm5haWxTSEEyNTYiOiI4YTZiNTJkZjQ5YTNlYjZkZDhlYjI3NTA1ZDM4N2M4ZDVmNjhhOWQyNDA1Y2FiZDQ3MmQ4ZmU4ZDI5YWZiMjk2In1dLCJyZXZpc2lvbiI6MSwic2NoZW1hIjoiZWt6YS1taXJyb3ItZnJlZS12MSJ9","signature":"5lFDQ8dRdcuHgEU08GEiWZGfA55oNV9o7wwJMFh2aqDXaRqRB2G\/i3PulLE6DjpSpEGJqrrctCp8FB73h1AqBw=="}"#.utf8)
    }

    func testOperatorSignedEnvelope() throws {
        let catalog = try AvatarCatalog(signed: juneCatalog)
        let june = try XCTUnwrap(catalog.avatars.first)
        XCTAssertEqual(june.id, "ekza:free:june")
        XCTAssertEqual(june.modelPath, "v1/mirror/free/\(june.sha256).usdz")
        XCTAssertEqual(june.bytes, 3_566_638)
        XCTAssertEqual(catalog.revision, 1)
        XCTAssertThrowsError(try AvatarCatalog(signed: juneCatalog, reservedSlugs: ["june"]))
        XCTAssertThrowsError(try AvatarCatalog(signed: juneCatalog, reservedHashes: [june.sha256]))
    }

    func testUntrustedPayloadAndLimits() throws {
        var modified = juneCatalog
        modified[23] = modified[23] == 65 ? 66 : 65
        XCTAssertThrowsError(try AvatarCatalog(signed: modified)) { error in
            XCTAssertEqual(error as? AvatarCatalog.Invalid, .signature)
        }
        XCTAssertThrowsError(try AvatarCatalog(signed: Data(count: 131073)))
        XCTAssertEqual(AvatarAssetIntegrity.sha256(of: Data("abc".utf8)),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertFalse(AvatarAssetIntegrity.isValidSHA256(String(repeating: "z", count: 64)))
    }
}
