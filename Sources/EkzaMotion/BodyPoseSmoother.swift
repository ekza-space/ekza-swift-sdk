import Foundation
import RealityKit
import simd

/// One Euro filter (Casiez et al. 2012) over a 4-lane vector. Heavy smoothing
/// while the signal is slow (hides ARKit joint jitter at rest) and light
/// smoothing while it moves fast (keeps limbs responsive).
public struct OneEuroFilter: Equatable {
    public var minCutoff: Float
    public var beta: Float
    public var derivativeCutoff: Float
    public var speedRamp: Float

    /// Last filtered output, nil until the first sample.
    public private(set) var lastValue: SIMD4<Float>?
    private var previousDerivative = SIMD4<Float>(repeating: 0)

    public init(minCutoff: Float, beta: Float, derivativeCutoff: Float = 1, speedRamp: Float = 0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.derivativeCutoff = derivativeCutoff
        self.speedRamp = speedRamp
    }

    public var isPrimed: Bool { lastValue != nil }

    public mutating func reset() {
        lastValue = nil
        previousDerivative = .zero
    }

    public mutating func filter(_ value: SIMD4<Float>, deltaTime: Float) -> SIMD4<Float> {
        guard value.x.isFinite, value.y.isFinite, value.z.isFinite, value.w.isFinite,
              deltaTime.isFinite else { return lastValue ?? .zero }
        guard let previous = lastValue, deltaTime > 0 else {
            lastValue = value
            previousDerivative = .zero
            return value
        }
        let rawDerivative = (value - previous) / deltaTime
        let derivativeAlpha = Self.alpha(cutoff: derivativeCutoff, deltaTime: deltaTime)
        let derivative = previousDerivative
            + (rawDerivative - previousDerivative) * derivativeAlpha
        // Keep the faster speed estimate from mistaking small alternating
        // errors for a gesture. This only gates the adaptive part of the
        // cutoff, so even very slow, deliberate motion still gets through.
        let speed = simd_length(derivative)
        let response = speedRamp > 0 ? min(1, speed / speedRamp) : 1
        let cutoff = minCutoff + beta * speed * response * response
        let alpha = Self.alpha(cutoff: cutoff, deltaTime: deltaTime)
        let filtered = previous + (value - previous) * alpha
        lastValue = filtered
        previousDerivative = derivative
        return filtered
    }

    private static func alpha(cutoff: Float, deltaTime: Float) -> Float {
        let tau = 1 / (2 * Float.pi * max(cutoff, 0.0001))
        return 1 / (1 + tau / deltaTime)
    }
}

public struct BodyPoseSmoothingParameters: Equatable, Sendable {
    /// Joint and root translations, metres and metres per second.
    public var translationMinCutoff: Float
    public var translationBeta: Float
    /// Quaternion components, unitless.
    public var rotationMinCutoff: Float
    public var rotationBeta: Float
    public var rotationDerivativeCutoff: Float = 1
    public var rotationSpeedRamp: Float = 0
    public var limbHold: TimeInterval = 0.18
    /// Exponential smoothing factor for the estimated person scale.
    public var scaleAlpha: Float
    /// Multiply the root by ARKit's `estimatedScaleFactor`. Off by default:
    /// ARKit already uses the factor to correct the body anchor's translation
    /// and reports joints at the neutral skeleton size, so scaling the entity
    /// again stretches the character.
    public var appliesPersonScale: Bool
    /// Frame deltas outside this range are clamped so a stall never produces a
    /// zero-alpha or a huge derivative.
    public var minimumDeltaTime: Float
    public var maximumDeltaTime: Float

    public static let `default` = BodyPoseSmoothingParameters(
        translationMinCutoff: 1.2,
        translationBeta: 4,
        rotationMinCutoff: 1.2,
        rotationBeta: 3,
        scaleAlpha: 0.12,
        appliesPersonScale: false,
        minimumDeltaTime: 1 / 120,
        maximumDeltaTime: 0.25
    )

    /// Pass-through: every filtered value equals its input.
    public static let none = BodyPoseSmoothingParameters(
        translationMinCutoff: 1_000_000,
        translationBeta: 0,
        rotationMinCutoff: 1_000_000,
        rotationBeta: 0,
        scaleAlpha: 1,
        appliesPersonScale: false,
        minimumDeltaTime: 1 / 120,
        maximumDeltaTime: 0.25
    )
}

public struct SmoothedBodyPose: Equatable {
    /// Body root in world space.
    public let root: Transform
    /// Smoothed estimate of the person's size relative to ARKit's neutral skeleton.
    public let personScale: Float
    /// Filtered joint transforms relative to each joint's parent, in ARKit
    /// skeleton order. Translations describe ARKit's neutral skeleton; whether
    /// they are applied to a rig is decided by `AvatarRigFit`.
    public let jointLocalTransforms: [Transform]
}

/// Filters a stream of raw ARKit body poses into a stable stream suitable for
/// driving a `BodyTrackedEntity` by hand.
public struct BodyPoseSmoother: Equatable {
    public let parameters: BodyPoseSmoothingParameters

    private var rootTranslation: OneEuroFilter
    private var rootRotation: OneEuroFilter
    private var jointTranslations: [OneEuroFilter] = []
    private var jointRotations: [OneEuroFilter] = []
    private var scale: Float?
    private var lastTimestamp: TimeInterval?
    private var lastOutput: SmoothedBodyPose?
    private var acceptedRoot: Transform?
    private var acceptedJoints: [Transform] = []
    private var pendingRoot: Transform?
    private var pendingJoints: [Transform?] = []
    private var lastDirectTracking: [TimeInterval?] = []
    private let responsiveJointIndices: Set<Int>

    public init(parameters: BodyPoseSmoothingParameters = .default, responsiveJointIndices: Set<Int> = []) {
        self.parameters = parameters
        self.responsiveJointIndices = responsiveJointIndices
        rootTranslation = OneEuroFilter(
            minCutoff: parameters.translationMinCutoff,
            beta: parameters.translationBeta
        )
        rootRotation = OneEuroFilter(
            minCutoff: parameters.rotationMinCutoff,
            beta: parameters.rotationBeta,
            derivativeCutoff: parameters.rotationDerivativeCutoff,
            speedRamp: parameters.rotationSpeedRamp
        )
    }

    public mutating func reset() {
        rootTranslation.reset()
        rootRotation.reset()
        jointTranslations.removeAll(keepingCapacity: true)
        jointRotations.removeAll(keepingCapacity: true)
        scale = nil
        lastTimestamp = nil
        acceptedRoot = nil
        lastOutput = nil
        acceptedJoints = []
        pendingRoot = nil
        pendingJoints = []
        lastDirectTracking = []
    }

    public mutating func smooth(
        bodyTransform: simd_float4x4,
        estimatedScaleFactor: Float,
        jointLocalTransforms: [simd_float4x4],
        timestamp: TimeInterval,
        jointIsTracked: [Bool] = []
    ) -> SmoothedBodyPose {
        if let lastOutput, !timestamp.isFinite || lastTimestamp.map({ timestamp <= $0 }) == true {
            return lastOutput
        }
        let timestamp = timestamp.isFinite ? timestamp : 0
        if let previous = lastTimestamp, timestamp - previous > 0.25 {
            reset()
        }
        let deltaTime = self.deltaTime(to: timestamp)
        lastTimestamp = timestamp

        if jointRotations.count != jointLocalTransforms.count {
            acceptedJoints = Array(repeating: .identity, count: jointLocalTransforms.count)
            pendingJoints = Array(repeating: nil, count: jointLocalTransforms.count)
            lastDirectTracking = Array(repeating: nil, count: jointLocalTransforms.count)
            jointTranslations = Array(
                repeating: OneEuroFilter(
                    minCutoff: parameters.translationMinCutoff,
                    beta: parameters.translationBeta
                ),
                count: jointLocalTransforms.count
            )
            jointRotations = jointLocalTransforms.indices.map { index in
                OneEuroFilter(
                    minCutoff: parameters.rotationMinCutoff,
                    beta: parameters.rotationBeta * (responsiveJointIndices.contains(index) ? 1.5 : 1),
                    derivativeCutoff: parameters.rotationDerivativeCutoff,
                    speedRamp: parameters.rotationSpeedRamp
                )
            }
        }

        let rawScale = estimatedScaleFactor.isFinite && estimatedScaleFactor > 0
            ? min(max(estimatedScaleFactor, 0.25), 4) : (scale ?? 1)
        let smoothedScale: Float
        if let previous = scale {
            smoothedScale = previous + (rawScale - previous) * parameters.scaleAlpha
        } else {
            smoothedScale = rawScale
        }
        scale = smoothedScale

        var rawRoot = BodyPoseValidity.isUsable(bodyTransform)
            ? Transform(matrix: bodyTransform) : (acceptedRoot ?? .identity)
        rawRoot = Self.accept(rawRoot, previous: acceptedRoot, pending: &pendingRoot, delta: deltaTime)
        acceptedRoot = rawRoot
        rawRoot.translation = Self.filter(
            &rootTranslation, translation: rawRoot.translation, deltaTime: deltaTime
        )
        rawRoot.rotation = Self.filter(
            &rootRotation, rotation: rawRoot.rotation, deltaTime: deltaTime
        )
        rawRoot.scale = parameters.appliesPersonScale
            ? SIMD3<Float>(repeating: smoothedScale)
            : .one

        var joints: [Transform] = []
        joints.reserveCapacity(jointLocalTransforms.count)
        for (index, matrix) in jointLocalTransforms.enumerated() {
            var transform = BodyPoseValidity.isUsable(matrix)
                ? Transform(matrix: matrix) : acceptedJoints[index]
            let directlyTracked = jointIsTracked.indices.contains(index) && jointIsTracked[index]
            if directlyTracked { lastDirectTracking[index] = timestamp }
            // ARKit always estimates some of its 91 joints. Only hold a joint
            // that recently lost direct observation, then accept its estimate.
            let hold = responsiveJointIndices.contains(index) ? parameters.limbHold : 0.18
            if !directlyTracked, let last = lastDirectTracking[index], timestamp - last < hold {
                transform = acceptedJoints[index]
            }
            transform = Self.accept(
                transform,
                previous: jointRotations[index].isPrimed ? acceptedJoints[index] : nil,
                pending: &pendingJoints[index], delta: deltaTime
            )
            acceptedJoints[index] = transform
            transform.translation = Self.filter(
                &jointTranslations[index],
                translation: transform.translation,
                deltaTime: deltaTime
            )
            transform.rotation = Self.filter(
                &jointRotations[index],
                rotation: transform.rotation,
                deltaTime: deltaTime
            )
            joints.append(transform)
        }

        let output = SmoothedBodyPose(
            root: rawRoot,
            personScale: smoothedScale,
            jointLocalTransforms: joints
        )
        lastOutput = output
        return output
    }

    /// Reject an isolated impossible jump; a consistent next observation confirms
    /// a real fast movement and is accepted instead of getting stuck indefinitely.
    private static func accept(
        _ value: Transform, previous: Transform?, pending: inout Transform?, delta: Float
    ) -> Transform {
        guard let previous else { return value }
        let distance = simd_distance(value.translation, previous.translation)
        let angle = 2 * acos(min(1, abs(simd_dot(value.rotation.vector, previous.rotation.vector))))
        if distance > 0.15 + 8 * delta || angle > 0.8 + 20 * delta {
            if let candidate = pending,
               simd_distance(candidate.translation, value.translation) < 0.15,
               abs(simd_dot(candidate.rotation.vector, value.rotation.vector)) > 0.9 {
                pending = nil
                return value
            }
            pending = value
            return previous
        }
        pending = nil
        return value
    }

    private func deltaTime(to timestamp: TimeInterval) -> Float {
        guard let lastTimestamp else { return parameters.minimumDeltaTime }
        let raw = Float(timestamp - lastTimestamp)
        return min(max(raw, parameters.minimumDeltaTime), parameters.maximumDeltaTime)
    }

    private static func filter(
        _ filter: inout OneEuroFilter,
        translation: SIMD3<Float>,
        deltaTime: Float
    ) -> SIMD3<Float> {
        guard translation.x.isFinite, translation.y.isFinite, translation.z.isFinite else { return translation }
        let filtered = filter.filter(
            SIMD4<Float>(translation.x, translation.y, translation.z, 0),
            deltaTime: deltaTime
        )
        return SIMD3<Float>(filtered.x, filtered.y, filtered.z)
    }

    private static func filter(
        _ filter: inout OneEuroFilter,
        rotation: simd_quatf,
        deltaTime: Float
    ) -> simd_quatf {
        var vector = rotation.vector
        guard vector.x.isFinite, vector.y.isFinite, vector.z.isFinite, vector.w.isFinite else {
            return rotation
        }
        // q and -q are the same rotation; keep the input on the same hemisphere
        // as the filter state so the components never interpolate through zero.
        if let previous = filter.lastValue, simd_dot(previous, vector) < 0 {
            vector = -vector
        }
        let filtered = filter.filter(vector, deltaTime: deltaTime)
        let length = simd_length(filtered)
        guard length > 0.0001 else { return rotation }
        return simd_quatf(vector: filtered / length)
    }
}

/// Maps a `BodyTrackedEntity`'s joint list onto ARKit's skeleton so the
/// entity can be posed from `ARSkeleton3D.jointLocalTransforms` directly.
public enum ARKitJointRemap {
    /// Returns, for every entity joint, the index of the ARKit joint with the
    /// same leaf name, or nil when any entity joint has no ARKit counterpart.
    public static func indexMap(
        entityJointNames: [String],
        arkitJointNames: [String]
    ) -> [Int]? {
        guard !entityJointNames.isEmpty else { return nil }
        var arkitIndices: [String: Int] = [:]
        arkitIndices.reserveCapacity(arkitJointNames.count)
        for (index, name) in arkitJointNames.enumerated() {
            guard arkitIndices.updateValue(index, forKey: leafName(name)) == nil else { return nil }
        }
        var map: [Int] = []
        map.reserveCapacity(entityJointNames.count)
        for name in entityJointNames {
            guard let index = arkitIndices[leafName(name)] else { return nil }
            map.append(index)
        }
        guard Set(map).count == map.count else { return nil }
        return map
    }

    /// ARKit joints that place the body rather than shape it: the root and
    /// its direct children (hips). Their translations must always come from
    /// ARKit, otherwise a rig whose hips sit 0.9 m above its own root floats
    /// that far above the tracked person. Every deeper joint is a bone whose
    /// length belongs to the rig in `AvatarRigFit.authored`.
    public static func placementJointIndices(parentIndices: [Int]) -> Set<Int> {
        var result: Set<Int> = []
        for (index, parent) in parentIndices.enumerated() {
            if parent < 0 {
                result.insert(index)
            } else if parent < parentIndices.count, parentIndices[parent] < 0 {
                result.insert(index)
            }
        }
        return result
    }

    public static func leafName(_ path: String) -> String {
        if let slash = path.lastIndex(of: "/") {
            return String(path[path.index(after: slash)...])
        }
        return path
    }
}

/// Canonical ARKit rigs share joint axes but can place the next joint off-axis.
/// Capture the unanimated USDZ exactly once. Never sample last frame's stretched
/// offsets as the rest pose, even when changing fit while tracking.
public struct AvatarPoseMapper: Sendable {
    public let rest: [Transform]
    public let sourceIndices: [Int]
    public let parents: [Int]
    public let feet: (left: Int, right: Int)?
    public let toes: (left: Int, right: Int)?
    public let sourceCount: Int
    private let placement: Set<Int>
    private let segments: [(parent: Int, child: Int, direction: SIMD3<Float>)]

    #if os(iOS)
    @MainActor
    public init?(entity: BodyTrackedEntity, sourceNames: [String], sourceParents: [Int]) {
        self.init(targetNames: entity.jointNames, rest: entity.jointTransforms,
                  sourceNames: sourceNames, sourceParents: sourceParents)
    }
    #endif

    public init?(targetNames: [String], rest: [Transform], sourceNames: [String], sourceParents: [Int]) {
        guard targetNames.count == rest.count, sourceNames.count == sourceParents.count,
              let indices = ARKitJointRemap.indexMap(entityJointNames: targetNames, arkitJointNames: sourceNames)
        else { return nil }
        let reverse = Dictionary(uniqueKeysWithValues: indices.enumerated().map { ($0.element, $0.offset) })
        let parents = indices.map { index -> Int in
            let parent = sourceParents[index]
            return parent == -1 ? -1 : (reverse[parent] ?? Int.max)
        }
        let names = Dictionary(uniqueKeysWithValues: targetNames.enumerated().map {
            (ARKitJointRemap.leafName($0.element), $0.offset)
        })
        func pair(_ suffix: String) -> (Int, Int)? {
            guard let left = names["left_" + suffix], let right = names["right_" + suffix] else { return nil }
            return (left, right)
        }
        self.rest = rest
        self.sourceIndices = indices
        self.sourceCount = sourceNames.count
        self.parents = parents
        self.placement = ARKitJointRemap.placementJointIndices(parentIndices: sourceParents)
        self.feet = pair("foot_joint")
        self.toes = pair("toes_joint")

        // Only rotate single-child limb segments. Shoulders, pelvis, hands
        // and feet retain the designer's stance, width and terminal twist.
        var segments: [(Int, Int, SIMD3<Float>)] = []
        for side in ["left_", "right_"] {
            for (start, end) in [("arm", "forearm"), ("forearm", "hand"),
                                 ("upLeg", "leg"), ("leg", "foot")] {
                guard let parent = names[side + start + "_joint"],
                      let child = names[side + end + "_joint"], parents[child] == parent else { continue }
                let offset = rest[parent].scale * rest[child].translation
                guard offset.x.isFinite, offset.y.isFinite, offset.z.isFinite, simd_length_squared(offset) > 1e-8 else { continue }
                segments.append((parent, child, simd_normalize(offset)))
            }
        }
        self.segments = segments
    }

    public func map(_ source: [Transform], fit: AvatarRigFit) -> [Transform]? {
        guard source.count == sourceCount else { return nil }
        var result = rest
        for (index, sourceIndex) in sourceIndices.enumerated() {
            let sample = source[sourceIndex]
            result[index].rotation = sample.rotation
            if fit == .arkitSkeleton || placement.contains(sourceIndex) {
                result[index].translation = sample.translation
            }
        }
        guard fit == .authored else { return result }

        // A bone points along its child's offset, in the parent's local frame.
        // Swing that offset onto the observed direction and undo the swing at
        // the next joint. The corrections cancel down the chain, preserving
        // wrist/ankle orientation without an accumulated roll or a length change.
        for (parent, child, direction) in segments {
            let offset = source[sourceIndices[child]].translation
            guard offset.x.isFinite, offset.y.isFinite, offset.z.isFinite, simd_length_squared(offset) > 1e-8 else { continue }
            let observed = simd_normalize(offset)
            // A reversed or perpendicular axis is outside this rig convention.
            guard simd_dot(direction, observed) > 0 else { continue }
            let swing = simd_quatf(from: direction, to: observed)
            result[parent].rotation = simd_normalize(result[parent].rotation * swing)
            result[child].rotation = simd_normalize(swing.inverse * result[child].rotation)
        }
        return result
    }
}
