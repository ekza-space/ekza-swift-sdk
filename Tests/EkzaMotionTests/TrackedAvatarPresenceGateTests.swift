import XCTest
import EkzaMotion

final class TrackedAvatarPresenceGateTests: XCTestCase {
    private let policy = TrackedAvatarPresencePolicy(
        holdDuration: 1.0,
        fadeOutDuration: 0.5,
        fadeInDuration: 0.2,
        previewDelay: 1.5
    )

    func testStartsHidden() {
        let gate = TrackedAvatarPresenceGate(policy: policy)
        XCTAssertEqual(gate.phase, .hidden)
        XCTAssertFalse(gate.isVisible)
        XCTAssertEqual(gate.opacity(at: 0), 0)
    }

    func testFadesInWhenBodyAppears() {
        var gate = TrackedAvatarPresenceGate(policy: policy)
        gate.bodyTracked(at: 10)
        XCTAssertTrue(gate.isVisible)
        XCTAssertFalse(gate.isFrozen)
        XCTAssertEqual(gate.opacity(at: 10.1), 0.5, accuracy: 0.001)

        gate.advance(to: 10.25)
        XCTAssertEqual(gate.phase, .tracking)
        XCTAssertEqual(gate.opacity(at: 10.25), 1)
    }

    func testSingleFrameDropoutKeepsAvatarVisibleAndFrozen() {
        var gate = TrackedAvatarPresenceGate(policy: policy)
        gate.bodyTracked(at: 0)
        gate.advance(to: 1)

        gate.bodyLost(at: 1.0)
        XCTAssertTrue(gate.isVisible)
        XCTAssertTrue(gate.isFrozen)
        XCTAssertEqual(gate.opacity(at: 1.016), 1)

        gate.advance(to: 1.016)
        gate.bodyTracked(at: 1.016)
        XCTAssertEqual(gate.phase, .tracking)
        XCTAssertFalse(gate.isFrozen)
    }

    func testHoldThenFadeThenHidden() {
        var gate = TrackedAvatarPresenceGate(policy: policy)
        gate.bodyTracked(at: 0)
        gate.advance(to: 1)
        gate.bodyLost(at: 5)

        gate.advance(to: 5.9)
        XCTAssertEqual(gate.phase, .holding(since: 5, opacity: 1))

        gate.advance(to: 6.0)
        XCTAssertEqual(gate.phase, .fading(startedAt: 6.0, fromOpacity: 1))
        XCTAssertTrue(gate.isFrozen)
        XCTAssertEqual(gate.opacity(at: 6.25), 0.5, accuracy: 0.001)

        gate.advance(to: 6.5)
        XCTAssertEqual(gate.phase, .hidden)
        XCTAssertFalse(gate.isVisible)
        XCTAssertFalse(gate.isTransient)
    }

    func testReacquireDuringFadeRampsBackFromCurrentOpacity() {
        var gate = TrackedAvatarPresenceGate(policy: policy)
        gate.bodyTracked(at: 0)
        gate.advance(to: 1)
        gate.bodyLost(at: 5)
        gate.advance(to: 6.0)
        gate.advance(to: 6.25)

        gate.bodyTracked(at: 6.25)
        XCTAssertEqual(gate.phase, .appearing(startedAt: 6.25, fromOpacity: 0.5))
        XCTAssertFalse(gate.isFrozen)
        XCTAssertEqual(gate.opacity(at: 6.35), 0.75, accuracy: 0.001)

        gate.advance(to: 6.45)
        XCTAssertEqual(gate.phase, .tracking)
    }

    func testRepeatedLossEventsDoNotRestartHold() {
        var gate = TrackedAvatarPresenceGate(policy: policy)
        gate.bodyTracked(at: 0)
        gate.advance(to: 1)
        gate.bodyLost(at: 2)
        gate.bodyLost(at: 2.5)
        gate.bodyLost(at: 2.9)

        gate.advance(to: 3.0)
        XCTAssertEqual(gate.phase, .fading(startedAt: 3.0, fromOpacity: 1))
    }

    func testZeroDurationsCollapseToInstantTransitions() {
        let instant = TrackedAvatarPresencePolicy(
            holdDuration: 0,
            fadeOutDuration: 0,
            fadeInDuration: 0,
            previewDelay: 0
        )
        var gate = TrackedAvatarPresenceGate(policy: instant)
        gate.bodyTracked(at: 1)
        XCTAssertEqual(gate.phase, .tracking)

        gate.bodyLost(at: 2)
        gate.advance(to: 2)
        XCTAssertEqual(gate.phase, .hidden)
    }

    func testResetHides() {
        var gate = TrackedAvatarPresenceGate(policy: policy)
        gate.bodyTracked(at: 0)
        gate.reset()
        XCTAssertEqual(gate.phase, .hidden)
    }
}
