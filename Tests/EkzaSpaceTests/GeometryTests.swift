import EkzaSpace
import XCTest
import simd

final class GeometryTests: XCTestCase {
    func testBuiltInMeshesUseValidIndicesAndPaletteCoordinates() {
        for location in MirrorLocation.allCases {
            let mesh = LocationGeometry(location.set)
            XCTAssertEqual(mesh.vertices.isEmpty, location == .green)
            XCTAssertEqual(mesh.indices.count % 3, 0)
            XCTAssertTrue(mesh.indices.allSatisfy { Int($0) < mesh.vertices.count })
            XCTAssertEqual(mesh.uv.count, mesh.vertices.count)
            XCTAssertTrue(mesh.vertices.allSatisfy { simd_length_squared($0).isFinite })
            XCTAssertTrue(mesh.uv.allSatisfy { $0.x > 0 && $0.x < 1 && $0.y == 0.5 })
        }
    }
}
