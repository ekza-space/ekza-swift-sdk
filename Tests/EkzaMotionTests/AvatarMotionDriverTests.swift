import EkzaMotion
import RealityKit
import XCTest
import simd

final class AvatarMotionDriverTests: XCTestCase {
    func testDriverPreservesRestLengthAndResetsOnPerformerChange() throws {
        let names = ["root", "hips", "arm"]
        let short = Transform(translation: [0.2, 0, 0])
        var driver = try XCTUnwrap(AvatarMotionDriver(
            targetNames: names, rest: [.identity, .identity, short],
            sourceNames: names, sourceParents: [-1, 0, 1]))
        let id = UUID()
        let matrices = [matrix_identity_float4x4, matrix_identity_float4x4,
                        Transform(translation: [0.8, 0, 0]).matrix]
        let first = try XCTUnwrap(driver.update(identifier: id, timestamp: 1,
                                                root: matrix_identity_float4x4, joints: matrices))
        XCTAssertEqual(first.jointLocalTransforms[2].translation, short.translation)
        let moved = Transform(translation: [2, 0, 1])
        let next = try XCTUnwrap(driver.update(identifier: UUID(), timestamp: 1.02,
                                               root: moved.matrix, joints: matrices))
        XCTAssertEqual(next.root.translation, moved.translation)
        XCTAssertNil(driver.update(identifier: id, timestamp: 2, root: moved.matrix, joints: []))
        XCTAssertNil(driver.update(identifier: id, timestamp: 3, root: moved.matrix,
                                   joints: matrices, tracked: [true]))
        XCTAssertNil(driver.update(identifier: id, timestamp: .nan, root: moved.matrix, joints: matrices))
    }
}
