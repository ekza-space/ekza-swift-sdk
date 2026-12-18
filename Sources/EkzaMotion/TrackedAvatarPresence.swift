import Foundation

/// Timing policy that keeps the tracked avatar on screen through brief ARKit
/// body-tracking dropouts. ARKit flips `ARBodyAnchor.isTracked` frame by frame
/// whenever confidence dips (limb leaves the frame, occlusion, fast motion), so
/// reacting to every flip makes the character strobe. Instead the last pose is
/// frozen for `holdDuration`, then faded out, and only then is the spatial
/// preview allowed to take over.
public struct TrackedAvatarPresencePolicy: Equatable, Sendable {
    /// How long the last tracked pose stays frozen in place after a dropout.
    public var holdDuration: TimeInterval
    /// Length of the opacity ramp that follows the hold.
    public var fadeOutDuration: TimeInterval
    /// Length of the opacity ramp used when the avatar (re)appears from hidden.
    public var fadeInDuration: TimeInterval
    /// Extra wait after the avatar is fully hidden before the floor preview appears.
    public var previewDelay: TimeInterval

    public init(holdDuration: TimeInterval, fadeOutDuration: TimeInterval,
                fadeInDuration: TimeInterval, previewDelay: TimeInterval) {
        self.holdDuration = holdDuration
        self.fadeOutDuration = fadeOutDuration
        self.fadeInDuration = fadeInDuration
        self.previewDelay = previewDelay
    }

    public static let `default` = TrackedAvatarPresencePolicy(
        holdDuration: 1.2,
        fadeOutDuration: 0.45,
        fadeInDuration: 0.2,
        previewDelay: 1.5
    )
}

/// Pure state machine behind the hold/fade behaviour. Feed it raw tracking
/// events plus clock ticks and read back the phase and opacity to apply.
public struct TrackedAvatarPresenceGate: Equatable {
    public enum Phase: Equatable {
        case hidden
        case appearing(startedAt: TimeInterval, fromOpacity: Float)
        case tracking
        case holding(since: TimeInterval, opacity: Float)
        case fading(startedAt: TimeInterval, fromOpacity: Float)
    }

    public let policy: TrackedAvatarPresencePolicy
    public private(set) var phase: Phase = .hidden

    public init(policy: TrackedAvatarPresencePolicy = .default) {
        self.policy = policy
    }

    /// The avatar should be rendered (possibly partially transparent).
    public var isVisible: Bool {
        if case .hidden = phase { return false }
        return true
    }

    /// The avatar should keep its last pose instead of following ARKit.
    public var isFrozen: Bool {
        switch phase {
        case .holding, .fading:
            return true
        case .hidden, .appearing, .tracking:
            return false
        }
    }

    /// True while a timed transition is in progress and `advance(to:)` must be
    /// called regularly.
    public var isTransient: Bool {
        switch phase {
        case .appearing, .holding, .fading:
            return true
        case .hidden, .tracking:
            return false
        }
    }

    public mutating func bodyTracked(at time: TimeInterval) {
        switch phase {
        case .hidden:
            phase = policy.fadeInDuration > 0
                ? .appearing(startedAt: time, fromOpacity: 0)
                : .tracking
        case .appearing, .tracking:
            break
        case .holding(_, let opacity):
            phase = opacity >= 1
                ? .tracking
                : .appearing(startedAt: time, fromOpacity: opacity)
        case .fading:
            phase = .appearing(startedAt: time, fromOpacity: opacity(at: time))
        }
    }

    public mutating func bodyLost(at time: TimeInterval) {
        switch phase {
        case .hidden, .holding, .fading:
            break
        case .tracking:
            phase = .holding(since: time, opacity: 1)
        case .appearing:
            phase = .holding(since: time, opacity: opacity(at: time))
        }
    }

    public mutating func advance(to time: TimeInterval) {
        switch phase {
        case .hidden, .tracking:
            break
        case .appearing(let startedAt, _):
            if time - startedAt >= policy.fadeInDuration {
                phase = .tracking
            }
        case .holding(let since, let opacity):
            if time - since >= policy.holdDuration {
                phase = .fading(startedAt: time, fromOpacity: opacity)
                if policy.fadeOutDuration <= 0 {
                    phase = .hidden
                }
            }
        case .fading(let startedAt, _):
            if time - startedAt >= policy.fadeOutDuration {
                phase = .hidden
            }
        }
    }

    public mutating func reset() {
        phase = .hidden
    }

    public func opacity(at time: TimeInterval) -> Float {
        switch phase {
        case .hidden:
            return 0
        case .tracking:
            return 1
        case .appearing(let startedAt, let fromOpacity):
            let progress = Self.progress(from: startedAt, to: time, over: policy.fadeInDuration)
            return fromOpacity + (1 - fromOpacity) * progress
        case .holding(_, let opacity):
            return opacity
        case .fading(let startedAt, let fromOpacity):
            let progress = Self.progress(from: startedAt, to: time, over: policy.fadeOutDuration)
            return fromOpacity * (1 - progress)
        }
    }

    private static func progress(
        from start: TimeInterval,
        to time: TimeInterval,
        over duration: TimeInterval
    ) -> Float {
        guard duration > 0 else { return 1 }
        return Float(min(max((time - start) / duration, 0), 1))
    }
}
