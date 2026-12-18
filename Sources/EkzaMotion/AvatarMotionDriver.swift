import Foundation
import RealityKit
import simd

/// One driver per target rig. Keep it alive between frames, and create it
/// before applying animations so the mapper captures the original bone lengths.
public struct AvatarMotionDriver {
    public let mapper: AvatarPoseMapper
    public let fit: AvatarRigFit
    private var smoother: BodyPoseSmoother
    private var continuity = BodyPoseContinuity()

    public init?(targetNames: [String], rest: [Transform],
                 sourceNames: [String], sourceParents: [Int],
                 fit: AvatarRigFit = .authored, profile: BodyMotionProfile = .balanced) {
        guard let mapper = AvatarPoseMapper(targetNames: targetNames, rest: rest,
                                            sourceNames: sourceNames, sourceParents: sourceParents)
        else { return nil }
        self.mapper = mapper
        self.fit = fit
        smoother = profile.makeSmoother(fit: fit, jointNames: sourceNames)
    }

    /// Use this after a tracking interruption, even for a short gap.
    public mutating func reset() {
        continuity.reset()
        smoother.reset()
    }

    /// Supply local joint matrices in source order and a time in seconds.
    /// Returns local transforms in target order and the filtered world root.
    public mutating func update(
        identifier: UUID, timestamp: TimeInterval, root: simd_float4x4,
        joints: [simd_float4x4], scale: Float = 1, tracked: [Bool] = []
    ) -> SmoothedBodyPose? {
        guard timestamp.isFinite, joints.count == mapper.sourceCount,
              tracked.isEmpty || tracked.count == joints.count else { return nil }
        if continuity.needsReset(identifier: identifier, timestamp: timestamp) { smoother.reset() }
        let pose = smoother.smooth(bodyTransform: root, estimatedScaleFactor: scale,
                                   jointLocalTransforms: joints, timestamp: timestamp,
                                   jointIsTracked: tracked)
        guard let mapped = mapper.map(pose.jointLocalTransforms, fit: fit) else { return nil }
        return SmoothedBodyPose(root: pose.root, personScale: pose.personScale, jointLocalTransforms: mapped)
    }
}

#if os(iOS)
import ARKit

extension AvatarMotionDriver {
    /// Creates a driver for the default ARKit 3D body skeleton.
    @MainActor public init?(entity: BodyTrackedEntity, fit: AvatarRigFit = .authored,
                            profile: BodyMotionProfile = .balanced) {
        let skeleton = ARSkeletonDefinition.defaultBody3D
        self.init(targetNames: entity.jointNames, rest: entity.jointTransforms,
                  sourceNames: skeleton.jointNames, sourceParents: skeleton.parentIndices,
                  fit: fit, profile: profile)
    }

    /// Call with the selected anchor and its ARFrame timestamp.
    public mutating func update(_ body: ARBodyAnchor, timestamp: TimeInterval) -> SmoothedBodyPose? {
        guard body.isTracked else { reset(); return nil }
        let skeleton = body.skeleton
        let joints = skeleton.jointLocalTransforms
        return update(identifier: body.identifier, timestamp: timestamp, root: body.transform,
                      joints: joints, scale: Float(body.estimatedScaleFactor),
                      tracked: joints.indices.map { skeleton.isJointTracked($0) })
    }
}
#endif
