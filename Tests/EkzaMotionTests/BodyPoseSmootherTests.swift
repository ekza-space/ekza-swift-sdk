import RealityKit
import XCTest
import simd
import EkzaMotion

final class BodyPoseSmootherTests: XCTestCase {
    private let frame: TimeInterval = 1.0 / 60.0

    func testOneEuroPassesFirstSampleThrough() {
        var filter = OneEuroFilter(minCutoff: 1, beta: 0)
        let value = SIMD4<Float>(1, 2, 3, 4)
        XCTAssertEqual(filter.filter(value, deltaTime: 0.016), value)
        XCTAssertTrue(filter.isPrimed)
    }

    func testOneEuroSuppressesJitterAtRest() {
        var filter = OneEuroFilter(minCutoff: 1.2, beta: 4)
        var maxDeviation: Float = 0
        _ = filter.filter(.zero, deltaTime: Float(frame))
        for index in 0..<240 {
            let jitter: Float = index.isMultiple(of: 2) ? 0.01 : -0.01
            let output = filter.filter(SIMD4<Float>(jitter, 0, 0, 0), deltaTime: Float(frame))
            if index > 30 {
                maxDeviation = max(maxDeviation, abs(output.x))
            }
        }
        XCTAssertLessThan(maxDeviation, 0.002)
    }

    func testOneEuroFollowsFastMotionClosely() {
        var filter = OneEuroFilter(minCutoff: 1.2, beta: 4)
        var lag: Float = 0
        for index in 0..<120 {
            // 2 m/s sweep.
            let x = Float(index) * Float(frame) * 2
            let output = filter.filter(SIMD4<Float>(x, 0, 0, 0), deltaTime: Float(frame))
            if index > 60 {
                lag = max(lag, x - output.x)
            }
        }
        XCTAssertLessThan(lag, 0.06)
    }

    func testPassThroughParametersLeaveInputUntouched() {
        var smoother = BodyPoseSmoother(parameters: .none)
        let root = Transform(
            scale: .one,
            rotation: simd_quatf(angle: 0.7, axis: SIMD3<Float>(0, 1, 0)),
            translation: SIMD3<Float>(0.3, 1.1, -2)
        )
        let joint = Transform(
            scale: .one,
            rotation: simd_quatf(angle: -0.4, axis: SIMD3<Float>(1, 0, 0)),
            translation: SIMD3<Float>(0, 0.2, 0)
        )
        var last: SmoothedBodyPose?
        for index in 0..<5 {
            last = smoother.smooth(
                bodyTransform: root.matrix,
                estimatedScaleFactor: 1.3,
                jointLocalTransforms: [joint.matrix],
                timestamp: Double(index) * frame
            )
        }
        let pose = try! XCTUnwrap(last)
        assertClose(pose.root.translation, root.translation)
        assertClose(pose.root.rotation, root.rotation)
        XCTAssertEqual(pose.root.scale.x, 1, accuracy: 0.0001)
        XCTAssertEqual(pose.personScale, 1.3, accuracy: 0.0001)
        XCTAssertEqual(pose.jointLocalTransforms.count, 1)
        assertClose(pose.jointLocalTransforms[0].rotation, joint.rotation)
        assertClose(pose.jointLocalTransforms[0].translation, joint.translation)
    }

    func testPersonScaleIsOnlyAppliedWhenRequested() {
        var parameters = BodyPoseSmoothingParameters.none
        parameters.appliesPersonScale = true
        var smoother = BodyPoseSmoother(parameters: parameters)
        let pose = smoother.smooth(
            bodyTransform: matrix_identity_float4x4,
            estimatedScaleFactor: 1.3,
            jointLocalTransforms: [],
            timestamp: 0
        )
        XCTAssertEqual(pose.root.scale.x, 1.3, accuracy: 0.0001)
    }

    func testRotationFilterHandlesQuaternionSignFlip() {
        var smoother = BodyPoseSmoother()
        let rotation = simd_quatf(angle: 0.5, axis: SIMD3<Float>(0, 0, 1))
        var last: SmoothedBodyPose?
        for index in 0..<30 {
            // Alternate q and -q: identical rotations, opposite components.
            let sign: Float = index.isMultiple(of: 2) ? 1 : -1
            let flipped = simd_quatf(vector: rotation.vector * sign)
            last = smoother.smooth(
                bodyTransform: matrix_identity_float4x4,
                estimatedScaleFactor: 1,
                jointLocalTransforms: [Transform(rotation: flipped).matrix],
                timestamp: Double(index) * frame
            )
        }
        let pose = try! XCTUnwrap(last)
        assertClose(pose.jointLocalTransforms[0].rotation, rotation)
    }

    func testJointCountChangeReprimesFilters() {
        var smoother = BodyPoseSmoother()
        _ = smoother.smooth(
            bodyTransform: matrix_identity_float4x4,
            estimatedScaleFactor: 1,
            jointLocalTransforms: [matrix_identity_float4x4, matrix_identity_float4x4],
            timestamp: 0
        )
        let pose = smoother.smooth(
            bodyTransform: matrix_identity_float4x4,
            estimatedScaleFactor: 1,
            jointLocalTransforms: [Transform(translation: SIMD3<Float>(1, 0, 0)).matrix],
            timestamp: frame
        )
        XCTAssertEqual(pose.jointLocalTransforms.count, 1)
        assertClose(pose.jointLocalTransforms[0].translation, SIMD3<Float>(1, 0, 0))
    }

    func testScaleIsSmoothedTowardsEstimate() {
        var smoother = BodyPoseSmoother()
        _ = smoother.smooth(
            bodyTransform: matrix_identity_float4x4,
            estimatedScaleFactor: 1,
            jointLocalTransforms: [],
            timestamp: 0
        )
        let pose = smoother.smooth(
            bodyTransform: matrix_identity_float4x4,
            estimatedScaleFactor: 2,
            jointLocalTransforms: [],
            timestamp: frame
        )
        XCTAssertGreaterThan(pose.personScale, 1)
        XCTAssertLessThan(pose.personScale, 2)
        XCTAssertEqual(pose.root.scale.x, 1)
    }

    func testJointRemapMatchesLeafNames() {
        let arkit = ["root", "hips_joint", "left_upLeg_joint"]
        let entity = ["root", "root/hips_joint", "root/hips_joint/left_upLeg_joint"]
        XCTAssertEqual(
            ARKitJointRemap.indexMap(entityJointNames: entity, arkitJointNames: arkit),
            [0, 1, 2]
        )
        XCTAssertEqual(
            ARKitJointRemap.indexMap(
                entityJointNames: ["root/hips_joint", "root"],
                arkitJointNames: arkit
            ),
            [1, 0]
        )
    }

    func testRigFitDecodesKnownAndUnknownValues() throws {
        let decoder = JSONDecoder()
        XCTAssertEqual(
            try decoder.decode([AvatarRigFit].self, from: Data("[\"arkit-skeleton\",\"authored\"]".utf8)),
            [.arkitSkeleton, .authored]
        )
        XCTAssertEqual(
            try decoder.decode([AvatarRigFit].self, from: Data("[\"future-mode\"]".utf8)),
            [.authored]
        )
    }

    func testPlacementJointsAreRootAndItsChildren() {
        // root(0) -> hips(1) -> spine(2) -> chest(3); root -> tail(4)
        let parents = [-1, 0, 1, 2, 0]
        XCTAssertEqual(
            ARKitJointRemap.placementJointIndices(parentIndices: parents),
            [0, 1, 4]
        )
        XCTAssertEqual(ARKitJointRemap.placementJointIndices(parentIndices: []), [])
    }

    func testJointRemapRejectsUnknownOrEmptyJoints() {
        let arkit = ["root", "hips_joint"]
        XCTAssertNil(
            ARKitJointRemap.indexMap(entityJointNames: ["root", "tail"], arkitJointNames: arkit)
        )
        XCTAssertNil(ARKitJointRemap.indexMap(entityJointNames: [], arkitJointNames: arkit))
    }

    private func assertClose(
        _ lhs: SIMD3<Float>, _ rhs: SIMD3<Float>,
        accuracy: Float = 0.001, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(lhs.x, rhs.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(lhs.y, rhs.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(lhs.z, rhs.z, accuracy: accuracy, file: file, line: line)
    }

    private func assertClose(
        _ lhs: simd_quatf, _ rhs: simd_quatf,
        accuracy: Float = 0.001, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(abs(simd_dot(lhs.vector, rhs.vector)), 1, accuracy: accuracy, file: file, line: line)
    }
}
