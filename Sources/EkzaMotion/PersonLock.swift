import CoreVideo
import CoreGraphics
import Foundation
import simd
import Vision

public enum PersonLockStatus: Equatable, Sendable {
    case automatic, finding, waiting, locked, missed, lost
}

/// Both Vision requests operate on the upright portrait image. ARKit's raw
/// image has a landscape, top-left origin. This conversion works both ways.
public enum PersonImageGeometry {
    public static func rotateAndFlip(_ point: CGPoint) -> CGPoint {
        CGPoint(x: 1 - point.y, y: 1 - point.x)
    }

    public static func person(at point: CGPoint, in people: [CGRect]) -> CGRect? {
        let hits = people.filter { $0.contains(point) }
        // A tap in the overlap doesn't tell us which person the user meant.
        return hits.count == 1 ? hits.first : nil
    }

    public static func person(matching tracked: CGRect, in people: [CGRect]) -> CGRect? {
        let candidates = people.filter { overlap($0, tracked) >= 0.32 }
        guard candidates.count == 1, let person = candidates.first,
              overlap(person, tracked) >= 0.48 else { return nil }
        return person
    }

    public static func overlap(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        let intersection = lhs.intersection(rhs)
        guard !intersection.isNull else { return 0 }
        let area = intersection.width * intersection.height
        let total = lhs.width * lhs.height + rhs.width * rhs.height - area
        return total > 0 ? area / total : 0
    }

    public static func matches(head: CGPoint, hips: CGPoint, person: CGRect) -> Bool {
        let padded = person.insetBy(dx: -person.width * 0.08, dy: -person.height * 0.06)
        return padded.contains(head) && padded.contains(hips)
            && head.y >= person.midY
            && abs(hips.x - person.midX) <= person.width * 0.38
    }
}

/// ARKit can report isolated new IDs and can jump even when its ID is reused.
/// A discontinuity must settle before it can drive the avatar or recording.
public struct StableBodySelection {
    public init() {}

    public struct Sample {
        public init(identifier: UUID, timestamp: TimeInterval, position: SIMD3<Float>, scale: Float) {
            self.identifier = identifier
            self.timestamp = timestamp
            self.position = position
            self.scale = scale
        }

        public let identifier: UUID
        public let timestamp: TimeInterval
        public let position: SIMD3<Float>
        public let scale: Float

        func follows(_ previous: Self) -> Bool {
            let elapsed = timestamp - previous.timestamp
            let distance = simd_distance(position, previous.position)
            let scaleChange = abs(scale - previous.scale) / max(scale, previous.scale, 0.01)
            return identifier == previous.identifier && elapsed > 0 && elapsed <= 0.30
                && distance <= 0.13 + 3 * Float(min(elapsed, 0.10)) && scaleChange <= 0.18
        }
    }

    private var accepted: Sample?
    private var candidate: (sample: Sample, since: TimeInterval, count: Int)?
    private var lockedIdentifier: UUID?

    public mutating func admit(_ sample: Sample?, lockToFirstBody: Bool = false) -> Bool {
        guard let sample, lockedIdentifier == nil || lockedIdentifier == sample.identifier else {
            candidate = nil
            return false
        }
        if let accepted, sample.follows(accepted) {
            self.accepted = sample
            candidate = nil
            return true
        }

        let pending = candidate.flatMap { sample.follows($0.sample) ? $0 : nil }
        let since = pending?.since ?? sample.timestamp
        let count = (pending?.count ?? 0) + 1
        guard count >= 4, sample.timestamp - since >= 0.12 else {
            candidate = (sample, since, count)
            return false
        }
        accepted = sample
        if lockToFirstBody { lockedIdentifier = sample.identifier }
        candidate = nil
        return true
    }
}

/// Called only on the Vision queue. The AR delegate submits at most one frame
/// at a time, so these synchronous requests never block pose or camera capture.
public final class PersonVisionTracker: @unchecked Sendable {
    public init() {}

    private let lock = NSLock()
    private var selectionID: UUID?
    private var observation: VNDetectedObjectObservation?
    private var sequence = VNSequenceRequestHandler()
    private let detector: VNDetectHumanRectanglesRequest = {
        let request = VNDetectHumanRectanglesRequest()
        request.upperBodyOnly = false
        return request
    }()

    public func analyze(_ image: CVPixelBuffer, selection: UUID, tap: CGPoint?) -> CGRect? {
        lock.lock()
        defer { lock.unlock() }
        if selectionID != selection {
            selectionID = selection
            sequence = VNSequenceRequestHandler()
            observation = nil
        }

        do {
            let handler = VNImageRequestHandler(cvPixelBuffer: image, orientation: .right)
            try handler.perform([detector])
            let people = (detector.results ?? []).filter { $0.confidence >= 0.5 }.map(\.boundingBox)
            if let tap {
                guard let box = PersonImageGeometry.person(at: tap, in: people) else { return nil }
                observation = VNDetectedObjectObservation(boundingBox: box)
                return box
            }

            guard let observation else { return nil }
            let request = VNTrackObjectRequest(detectedObjectObservation: observation)
            request.trackingLevel = .accurate
            try sequence.perform([request], on: image, orientation: .right)
            guard let tracked = request.results?.first as? VNDetectedObjectObservation,
                  tracked.confidence >= 0.55,
                  PersonImageGeometry.overlap(observation.boundingBox, tracked.boundingBox) >= 0.36,
                  let person = PersonImageGeometry.person(matching: tracked.boundingBox, in: people) else {
                return nil
            }
            self.observation = tracked
            return person
        } catch {
            return nil
        }
    }
}
