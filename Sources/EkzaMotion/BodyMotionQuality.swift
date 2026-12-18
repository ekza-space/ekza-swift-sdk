import Foundation
import RealityKit
import simd

public enum BodyMotionProfile: String, CaseIterable, Identifiable, Sendable {
    case balanced, steady, responsive
    public var id: String { rawValue }

    public func makeSmoother(fit: AvatarRigFit, jointNames: [String]) -> BodyPoseSmoother {
        var tuning = parameters
        if fit == .authored {
            // Estimate angular speed over a shorter window so a quick reversal
            // opens the filter before the gesture is already over. Keep the
            // minimum cutoff at rest and do not amplify the actual angles.
            switch self {
            case .steady:
                tuning.limbHold = 0.10
            case .balanced:
                tuning.rotationDerivativeCutoff = 4
                // Quaternion component speed ≈ half angular speed in rad/s.
                tuning.rotationSpeedRamp = 0.24
                tuning.rotationBeta = 4
                tuning.limbHold = 0.06
            case .responsive:
                tuning.rotationDerivativeCutoff = 6
                tuning.rotationSpeedRamp = 0.24
                tuning.limbHold = 0.04
            }
        }
        let limbs: Set<String> = ["shoulder_1", "arm", "forearm", "hand", "upLeg", "leg", "foot"]
        let responsive = jointNames.indices.filter { index in
            let name = ARKitJointRemap.leafName(jointNames[index])
            if fit == .arkitSkeleton {
                return ["arm", "hand", "leg", "foot"].contains { name.lowercased().contains($0) }
            }
            guard let side = name.firstIndex(of: "_"), name.hasSuffix("_joint") else { return false }
            return limbs.contains(String(name[name.index(after: side)...].dropLast("_joint".count)))
        }
        return BodyPoseSmoother(parameters: tuning, responsiveJointIndices: Set(responsive))
    }

    public var parameters: BodyPoseSmoothingParameters {
        var result = BodyPoseSmoothingParameters.default
        switch self {
        case .balanced: break
        case .steady:
            result.translationMinCutoff = 0.7
            result.rotationMinCutoff = 0.7
            result.translationBeta = 2
            result.rotationBeta = 2
        case .responsive:
            result.translationMinCutoff = 2.5
            result.rotationMinCutoff = 2.5
            result.translationBeta = 6
            result.rotationBeta = 5
        }
        return result
    }
}

public enum BodyPoseValidity {
    /// Check before decomposing a matrix: a finite singular matrix also produces
    /// invalid quaternions. ARKit poses are affine, right-handed rigid transforms.
    public static func isUsable(_ matrix: simd_float4x4) -> Bool {
        for column in 0..<4 {
            for row in 0..<4 where !matrix[column][row].isFinite || abs(matrix[column][row]) > 10_000 { return false }
        }
        let determinant = simd_determinant(matrix)
        return determinant.isFinite && determinant > 0.0001
            && abs(matrix[0][3]) < 0.001 && abs(matrix[1][3]) < 0.001
            && abs(matrix[2][3]) < 0.001 && abs(matrix[3][3] - 1) < 0.001
    }
}

public struct BodyPoseContinuity {
    public init() {}

    private var identifier: UUID?
    private var timestamp: TimeInterval?
    private var lost = false

    public mutating func markLost() { lost = true }
    public mutating func reset() { self = Self() }
    /// A short explicit dropout also breaks continuity, regardless of hold/fade UI.
    public mutating func needsReset(identifier: UUID, timestamp: TimeInterval) -> Bool {
        let reset = lost || self.identifier != identifier
            || self.timestamp.map { timestamp <= $0 || timestamp - $0 > 0.25 } == true
        self.identifier = identifier
        self.timestamp = timestamp
        lost = false
        return reset
    }
}

/// Small world-space root corrections reduce foot sliding while standing. No
/// bone translations or lengths are changed. This is deliberately bounded drift
/// compensation, not ground detection or a replacement for a two-leg IK solver.
public struct FootPlantStabilizer {
    public init() {}

    private var previous: SIMD3<Float>?
    private var candidate: SIMD3<Float>?
    private var planted: SIMD3<Float>?
    private var stableSince: TimeInterval?
    private var lastTime: TimeInterval?
    private var selectedFoot: Int?
    private var correction = SIMD3<Float>.zero

    public mutating func reset() { self = Self() }

    public mutating func update(feet: [SIMD3<Float>], timestamp: TimeInterval) -> SIMD3<Float> {
        guard feet.count == 2, feet.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }), timestamp.isFinite else {
            reset()
            return .zero
        }
        let index: Int
        if let selectedFoot, feet[selectedFoot].y <= feet[1 - selectedFoot].y + 0.025 {
            index = selectedFoot
        } else {
            index = feet[0].y <= feet[1].y ? 0 : 1
        }
        let point = feet[index]
        let delta = lastTime.map { timestamp - $0 } ?? 0
        if selectedFoot != index || delta <= 0 || delta > 0.25 {
            reset()
        }
        defer { previous = point; lastTime = timestamp; selectedFoot = index }
        let speed = previous.map { simd_distance(point, $0) / Float(max(delta, 1 / 120)) } ?? 0
        let displaced = planted.map { simd_distance(point, $0) > 0.05 || point.y - $0.y > 0.025 } ?? false
        if speed > 0.22 || displaced {
            planted = nil
            candidate = nil
            stableSince = nil
        } else if planted == nil {
            if candidate == nil || simd_distance(point, candidate!) > 0.015 {
                candidate = point
                stableSince = timestamp
            }
            if let stableSince, timestamp - stableSince >= 0.15 {
                planted = point
            }
        }
        var target = planted.map { $0 - point } ?? .zero
        // Horizontal correction only: height changes can be intentional squats.
        target.y = 0
        let length = simd_length(target)
        if length > 0.04 { target *= 0.04 / length }
        let alpha = Float(1 - exp(-max(delta, 1 / 120) * 20))
        correction += (target - correction) * alpha
        return correction
    }

    public static func worldPositions(
        joints: [Transform], parents: [Int], root: Transform
    ) -> [SIMD3<Float>]? {
        guard joints.count == parents.count else { return nil }
        var matrices = Array(repeating: matrix_identity_float4x4, count: joints.count)
        // Our canonical rig is parent-first. Reject malformed hierarchies rather
        // than recursively following untrusted parents or mixing coordinate spaces.
        for index in joints.indices {
            let parent = parents[index]
            guard parent >= -1, parent < index else { return nil }
            matrices[index] = (parent < 0 ? root.matrix : matrices[parent]) * joints[index].matrix
        }
        return matrices.map { SIMD3<Float>($0.columns.3.x, $0.columns.3.y, $0.columns.3.z) }
    }
}
