import Foundation
import RealityKit
import XCTest
import simd
import EkzaMotion

final class BodyMotionQualityTests: XCTestCase {
    func testMalformedFirstPoseAndRecoveryStayFinite() {
        var smoother = BodyPoseSmoother()
        var invalid = matrix_identity_float4x4
        invalid[3][0] = .nan
        let bad = smoother.smooth(bodyTransform: invalid, estimatedScaleFactor: .infinity,
                                  jointLocalTransforms: [simd_float4x4()], timestamp: .nan)
        XCTAssertTrue(BodyPoseValidity.isUsable(bad.root.matrix))
        XCTAssertTrue(BodyPoseValidity.isUsable(bad.jointLocalTransforms[0].matrix))
        let recovered = smoother.smooth(bodyTransform: matrix_identity_float4x4, estimatedScaleFactor: 1,
                                        jointLocalTransforms: [matrix_identity_float4x4], timestamp: 1)
        XCTAssertEqual(recovered.root, .identity)
    }

    func testBadTimestampCannotEraseTheLastGoodPose() {
        var smoother = BodyPoseSmoother()
        let valid = smoother.smooth(bodyTransform: Transform(translation: [2, 1, -3]).matrix,
                                     estimatedScaleFactor: 1, jointLocalTransforms: [], timestamp: 1)
        let invalid = smoother.smooth(bodyTransform: matrix_identity_float4x4,
                                       estimatedScaleFactor: .nan, jointLocalTransforms: [], timestamp: .nan)
        XCTAssertEqual(invalid, valid)
        let late = smoother.smooth(bodyTransform: matrix_identity_float4x4,
                                    estimatedScaleFactor: 1, jointLocalTransforms: [], timestamp: 0.5)
        XCTAssertEqual(late, valid)
    }

    func testIsolatedTeleportIsRejectedButConfirmedMovementRecovers() {
        var smoother = BodyPoseSmoother(parameters: .none)
        func root(_ x: Float) -> simd_float4x4 { Transform(translation: [x, 0, 0]).matrix }
        _ = smoother.smooth(bodyTransform: root(0), estimatedScaleFactor: 1, jointLocalTransforms: [], timestamp: 0)
        let spike = smoother.smooth(bodyTransform: root(20), estimatedScaleFactor: 1, jointLocalTransforms: [], timestamp: 1 / 60)
        XCTAssertEqual(spike.root.translation.x, 0)
        let normal = smoother.smooth(bodyTransform: root(0.02), estimatedScaleFactor: 1, jointLocalTransforms: [], timestamp: 2 / 60)
        XCTAssertEqual(normal.root.translation.x, 0.02, accuracy: 0.001)
        _ = smoother.smooth(bodyTransform: root(2), estimatedScaleFactor: 1, jointLocalTransforms: [], timestamp: 3 / 60)
        let confirmed = smoother.smooth(bodyTransform: root(2.01), estimatedScaleFactor: 1, jointLocalTransforms: [], timestamp: 4 / 60)
        XCTAssertEqual(confirmed.root.translation.x, 2.01, accuracy: 0.001)
    }

    func testGapReprimesInsteadOfDraggingOldPose() {
        var smoother = BodyPoseSmoother()
        _ = smoother.smooth(bodyTransform: matrix_identity_float4x4, estimatedScaleFactor: 1,
                            jointLocalTransforms: [], timestamp: 0)
        let pose = smoother.smooth(bodyTransform: Transform(translation: [5, 0, 0]).matrix,
                                   estimatedScaleFactor: 1, jointLocalTransforms: [], timestamp: 1)
        XCTAssertEqual(pose.root.translation.x, 5)
        var continuity = BodyPoseContinuity()
        let id = UUID()
        XCTAssertTrue(continuity.needsReset(identifier: id, timestamp: 0))
        XCTAssertFalse(continuity.needsReset(identifier: id, timestamp: 0.01))
        continuity.markLost()
        XCTAssertTrue(continuity.needsReset(identifier: id, timestamp: 0.02))
        XCTAssertTrue(continuity.needsReset(identifier: UUID(), timestamp: 0.03))
    }

    func testUnobservedJointHeldBrieflyThenUsesEstimate() {
        var smoother = BodyPoseSmoother(parameters: .none)
        let rest = matrix_identity_float4x4
        let moved = Transform(rotation: simd_quatf(angle: 0.2, axis: [0, 1, 0])).matrix
        _ = smoother.smooth(bodyTransform: rest, estimatedScaleFactor: 1, jointLocalTransforms: [rest], timestamp: 0, jointIsTracked: [true])
        let held = smoother.smooth(bodyTransform: rest, estimatedScaleFactor: 1, jointLocalTransforms: [moved], timestamp: 0.1, jointIsTracked: [false])
        XCTAssertEqual(held.jointLocalTransforms[0].rotation.angle, 0, accuracy: 0.001)
        let estimate = smoother.smooth(bodyTransform: rest, estimatedScaleFactor: 1, jointLocalTransforms: [moved], timestamp: 0.2, jointIsTracked: [false])
        XCTAssertEqual(estimate.jointLocalTransforms[0].rotation.angle, 0.2, accuracy: 0.001)
    }

    func testTwentyMinuteSequenceWithJitterGapsAndSpikes() {
        var smoother = BodyPoseSmoother()
        var maximumError: Float = 0
        for frame in 0..<(20 * 60 * 60) {
            let x = Float(sin(Double(frame) / 300))
            var root = Transform(translation: [x, 1, -2]).matrix
            if frame.isMultiple(of: 701) { root[0][0] = .nan }
            let pose = smoother.smooth(bodyTransform: root, estimatedScaleFactor: frame.isMultiple(of: 997) ? .nan : 1,
                                       jointLocalTransforms: [root], timestamp: Double(frame) / 60)
            XCTAssertTrue(BodyPoseValidity.isUsable(pose.root.matrix))
            XCTAssertTrue(BodyPoseValidity.isUsable(pose.jointLocalTransforms[0].matrix))
            if frame > 60 { maximumError = max(maximumError, abs(pose.root.translation.x - x)) }
        }
        XCTAssertLessThan(maximumError, 0.04)
    }

    func testFootDriftCorrectionIsBoundedAndReleasesOnStep() {
        var stabilizer = FootPlantStabilizer()
        var correction = SIMD3<Float>.zero
        for frame in 0..<90 {
            let drift: Float = frame > 30 ? Float(frame - 30) * 0.0005 : 0
            correction = stabilizer.update(feet: [[drift, 0, 0], [0.2 + drift, 0.01, 0]], timestamp: Double(frame) / 60)
            XCTAssertLessThanOrEqual(simd_length(correction), 0.04001)
            XCTAssertEqual(correction.y, 0)
        }
        XCTAssertLessThan(correction.x, -0.015)
        for frame in 90..<120 {
            correction = stabilizer.update(feet: [[0.15, 0.1, 0], [0.2, 0, 0]], timestamp: Double(frame) / 60)
        }
        XCTAssertLessThan(simd_length(correction), 0.001)
    }

    func testRigProportionsPreservedAndBadParentsRejected() {
        for length: Float in [0.2, 0.5, 1.2] {
            let joints = [Transform.identity, Transform(translation: [0, -length, 0]), Transform(translation: [0, -length, 0])]
            let positions = FootPlantStabilizer.worldPositions(joints: joints, parents: [-1, 0, 1], root: Transform(translation: [0, 3, 0]))!
            XCTAssertEqual(simd_distance(positions[0], positions[1]), length, accuracy: 0.0001)
            XCTAssertEqual(simd_distance(positions[1], positions[2]), length, accuracy: 0.0001)
        }
        XCTAssertNil(FootPlantStabilizer.worldPositions(joints: [.identity], parents: [0], root: .identity))
        XCTAssertNil(ARKitJointRemap.indexMap(entityJointNames: ["root", "a/root"], arkitJointNames: ["root"]))
    }

    func testAuthoredQuickReversalsAndStationaryNoise() {
        for fps in [30, 60] {
            // Measure amplitude and phase at the input frequency after warmup.
            // Taking only the largest angle would miss a delayed response.
            var motion = BodyMotionProfile.balanced.makeSmoother(fit: .authored, jointNames: ["left_arm_joint"])
            var noise = motion
            var sine = 0.0, cosine = 0.0, peakNoise = 0.0
            func sample(_ filter: inout BodyPoseSmoother, _ degrees: Double, _ time: Double) -> Double {
                let rotation = simd_quatf(angle: Float(degrees) * .pi / 180, axis: [0, 0, 1])
                let output = filter.smooth(
                    bodyTransform: matrix_identity_float4x4, estimatedScaleFactor: 1,
                    jointLocalTransforms: [Transform(rotation: rotation).matrix],
                    timestamp: time, jointIsTracked: [true]
                ).jointLocalTransforms[0].rotation
                return Double(atan2(output.imag.z, output.real)) * 360 / .pi
            }
            for frame in 0..<(6 * fps) {
                let time = Double(frame) / Double(fps)
                let phase = 2 * Double.pi * 3 * time
                let angle = sample(&motion, 10 * sin(phase), time)
                let jitter = sample(&noise, frame.isMultiple(of: 2) ? 1 : -1, time)
                guard time >= 2 else { continue }
                sine += angle * sin(phase)
                cosine += angle * cos(phase)
                peakNoise = max(peakNoise, abs(jitter))
            }
            let amplitude = 2 * hypot(sine, cosine) / Double(4 * fps)
            let delay = -atan2(cosine, sine) / (2 * .pi * 3)
            XCTAssertTrue((9...10.2).contains(amplitude), "Amplitude \(amplitude)° at \(fps) fps")
            XCTAssertTrue((0...0.022).contains(delay), "Delay \(delay) s at \(fps) fps")
            XCTAssertLessThan(peakNoise, fps == 30 ? 0.13 : 0.07)
        }
    }

    func testBriefOcclusionResumesEstimatedLimbMotionWithoutAcceptingSpikes() {
        let names = ["root/left_shoulder_1_joint", "left_forearm_joint", "right_upLeg_joint",
                     "right_foot_joint", "left_handIndex_1_joint"]
        var smoother = BodyMotionProfile.balanced.makeSmoother(fit: .authored, jointNames: names)
        func update(time: Double, angle: Float, tracked: Bool) -> [Transform] {
            let joint = Transform(rotation: simd_quatf(angle: angle, axis: [0, 1, 0]))
            return smoother.smooth(
                bodyTransform: matrix_identity_float4x4, estimatedScaleFactor: 1,
                jointLocalTransforms: Array(repeating: joint.matrix, count: names.count),
                timestamp: time, jointIsTracked: Array(repeating: tracked, count: names.count)
            ).jointLocalTransforms
        }
        _ = update(time: 0, angle: 0, tracked: true)
        let spike = update(time: 0.016, angle: 2.5, tracked: true)
        XCTAssertLessThan(spike[1].rotation.angle, 0.001)
        let held = update(time: 0.032, angle: 0.4, tracked: false)
        XCTAssertLessThan(held[1].rotation.angle, 0.001)
        let moving = update(time: 0.083, angle: 0.4, tracked: false)
        for limb in moving.prefix(4) {
            XCTAssertGreaterThan(limb.rotation.angle, 0.15)
            XCTAssertLessThanOrEqual(limb.rotation.angle, 0.401)
        }
        XCTAssertLessThan(moving[4].rotation.angle, 0.001)
    }

    func testRemapIsIndependentOfOrderAndNeverReusesStretchedBones() throws {
        let names = ["root", "hips_joint", "right_arm_joint", "right_forearm_joint", "right_hand_joint"]
        let parents = [-1, 0, 1, 2, 3]
        let source = [
            Transform.identity, Transform(translation: [0.1, 0, 0]),
            Transform(rotation: simd_quatf(angle: 1.2, axis: [0, 0, 1]), translation: [-0.3, 0.4, 0]),
            Transform(rotation: simd_quatf(angle: 0.75, axis: [0, 1, 0]), translation: [-0.3, 0, 0]),
            Transform(translation: [-0.28, 0, 0])
        ]
        var rest = source
        rest[1].translation.y = 0.9
        rest[3].translation = [-0.15, 0.04, 0.02]
        rest[4].translation = [-0.19, 0, -0.03]
        rest[4].scale = [0.9, 0.9, 0.9]
        let order = [1, 4, 3, 2, 0]
        let mapper = try XCTUnwrap(AvatarPoseMapper(
            targetNames: order.map { names[$0] }, rest: order.map { rest[$0] },
            sourceNames: names, sourceParents: parents
        ))
        XCTAssertNil(mapper.map(Array(source.dropLast()), fit: .authored))
        let stretched = try XCTUnwrap(mapper.map(source, fit: .arkitSkeleton))
        let result = try XCTUnwrap(mapper.map(source, fit: .authored))
        for (target, index) in order.enumerated() {
            XCTAssertEqual(stretched[target].translation, source[index].translation)
            XCTAssertEqual(stretched[target].rotation, source[index].rotation)
            XCTAssertEqual(result[target].translation, index < 2 ? source[index].translation : rest[index].translation)
            XCTAssertEqual(result[target].scale, rest[index].scale)
        }
        var invalid = source
        invalid[3].translation = .zero
        invalid[4].translation = [0.3, 0, 0]
        let fallback = try XCTUnwrap(mapper.map(invalid, fit: .authored))
        XCTAssertEqual(fallback.map(\.rotation), order.map { source[$0].rotation })
    }
}
