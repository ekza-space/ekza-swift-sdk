import Foundation
import XCTest
import EkzaSpace

final class EkzaRoomLocationTests: XCTestCase {
    private typealias Record = [String: Any]

    private func object(_ kind: String = "cube", id: String = "one", _ fields: Record = [:]) -> Record {
        let base: Record = [
            "id": id, "label": "One", "kind": kind,
            "position": [0, 1, -5], "rotation": [0, 0, 0],
            "scale": [1, 2, 3], "color": "#0AaBFF"
        ]
        return base.merging(fields) { _, new in new }
    }

    private func state(_ objects: [Record], fields: Record = [:]) -> Record {
        let room: Record = [
            "version": 2, "environmentId": "studio-grid",
            "objects": objects, "updatedAt": 1_730_000_000_000
        ]
        return room.merging(fields) { _, new in new }
    }

    private func decode(_ room: Record) throws -> EkzaRoomLocation {
        try EkzaRoomLocation.decode(JSONSerialization.data(withJSONObject: room))
    }

    func testSpacePrimitiveDimensionsAndColor() throws {
        let scene = try decode(state([
            object(), object("sphere", id: "orb"), object("cone", id: "peak"), object("torus", id: "rim")
        ]))
        XCTAssertEqual(scene.name, "Ekza Space")
        let parts = scene.set.parts
        XCTAssertEqual(parts.count, 5)
        XCTAssertEqual(parts.map(\.kind), [.box, .sphere, .cone, .torus, .box])
        XCTAssertEqual(parts[0].position, [0, 1, -5])
        XCTAssertEqual(parts[0].color, 0x0AABFF)
        XCTAssertEqual(parts[0].size, [1, 2, 3])
        XCTAssertEqual(parts[1].size, SIMD3<Float>(1, 2, 3) * 1.2)
        XCTAssertEqual(parts[2].size, SIMD3<Float>(1, 2, 3) * [1.1, 1.2, 1.1])
        XCTAssertEqual(parts[3].size, SIMD3<Float>(1, 2, 3) * [1.46, 1.46, 0.36])
        let floor = try XCTUnwrap(parts.last)
        XCTAssertLessThan(floor.position.y + floor.size.y / 2, 0)
    }

    func testPresetSupportsSpaceV1WithoutTimestampAndKeepsRelativePlacement() throws {
        let turn = [0, Double.pi / 2, 0]
        let wall = object("cube", id: "entrance", [
            "position": [0, 1, 1], "rotation": turn, "scale": [4, 2, 0.1]
        ])
        let payload: Record = [
            "id": "gate", "label": "  Front gate ", "description": "",
            "state": ["version": 1, "environmentId": "cosmic-grass", "objects": [wall, object()]] as Record
        ]
        let preset = try decode(payload)
        XCTAssertEqual(preset.name, "Front gate")
        // With a quarter turn around Y, the wall is now four metres deep.
        let parts = preset.set.parts
        XCTAssertEqual(parts[0].position.z, -3, accuracy: 0.0001)
        XCTAssertEqual(parts[0].position.z - parts[1].position.z, 6, accuracy: 0.0001)
        XCTAssertEqual(parts[0].rotation.y, Float.pi / 2, accuracy: 0.0001)
    }

    func testUnsafeOrUnsupportedContentCannotPartiallyLoad() {
        for kind in ["model", "experience", "link", "script", "unknown"] {
            XCTAssertThrowsError(try decode(state([object(), object(kind, id: "two")])), kind)
        }
        for field in ["script", "manifestUrl", "modelDataUrl", "linkUrl", "releaseId"] {
            XCTAssertThrowsError(try decode(state([object("cube", [field: "untrusted"])])), field)
        }
        XCTAssertThrowsError(try decode(state([object()], fields: ["script": "untrusted"])))
        XCTAssertThrowsError(try decode(["state": state([object()]), "label": "X", "id": "x", "script": "x"]))
    }

    func testMalformedTransformsColorsAndIdentifiersAreRejected() {
        let badFields: [Record] = [
            ["scale": [0, 1, 1]], ["scale": [1, -1, 1]], ["position": [0, 0, 65]],
            ["rotation": [0, 0]], ["position": [1, 2, true] as [Any]], ["rotation": [0, 0, 11_000]],
            ["id": ""], ["label": String(repeating: "字", count: 22)], ["color": "#xyz123"],
            ["color": "#+abcde"], ["color": "#abcd"], ["color": "112233"]
        ]
        for fields in badFields {
            XCTAssertThrowsError(try decode(state([object("sphere", fields)])), "\(fields)")
        }
        XCTAssertThrowsError(try decode(state([object(), object()])))
        XCTAssertThrowsError(try decode(state([])))
        for fields: Record in [["version": 3], ["version": true], ["environmentId": "unknown"], ["updatedAt": -1]] {
            XCTAssertThrowsError(try decode(state([object()], fields: fields)))
        }
    }

    func testDocumentAndGeometryLimits() throws {
        let objects = (0...200).map { object(id: String($0)) }
        XCTAssertThrowsError(try decode(state(objects)))
        XCTAssertNoThrow(try decode(state(Array(objects.prefix(200)))))
        let oversized = Data(repeating: 32, count: EkzaRoomLocation.maximumBytes + 1)
        XCTAssertThrowsError(try EkzaRoomLocation.decode(oversized)) { error in
            XCTAssertEqual(error as? EkzaRoomLocation.Failure, .tooLarge)
        }
        XCTAssertThrowsError(try EkzaRoomLocation.decode(Data("[]".utf8)))
    }
}
