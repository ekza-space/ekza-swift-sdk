import CoreGraphics
import XCTest
import EkzaMotion

final class PersonLockTests: XCTestCase {
    func testTapSelectsOnlyAnUnambiguousPerson() {
        let left = CGRect(x: 0.10, y: 0.10, width: 0.30, height: 0.80)
        let right = CGRect(x: 0.38, y: 0.15, width: 0.30, height: 0.75)
        XCTAssertEqual(PersonImageGeometry.person(at: CGPoint(x: 0.25, y: 0.5), in: [left, right]), left)
        XCTAssertEqual(PersonImageGeometry.person(at: CGPoint(x: 0.55, y: 0.5), in: [left, right]), right)
        XCTAssertNil(PersonImageGeometry.person(at: CGPoint(x: 0.39, y: 0.5), in: [left, right]))
        XCTAssertNil(PersonImageGeometry.person(at: CGPoint(x: 0.95, y: 0.5), in: [left, right]))
    }

    func testVisionMatchWaitsForOverlapToClear() {
        let current = CGRect(x: 0.20, y: 0.10, width: 0.32, height: 0.80)
        let farAway = current.offsetBy(dx: 0.50, dy: 0)
        let occluder = current.offsetBy(dx: 0.10, dy: 0)
        XCTAssertEqual(PersonImageGeometry.person(matching: current, in: [farAway, current]), current)
        XCTAssertNil(PersonImageGeometry.person(matching: current, in: [farAway]))
        XCTAssertNil(PersonImageGeometry.person(matching: current, in: [current, occluder]))
    }

    func testPoseMustHaveItsHeadAndHipsInsideTheSelectedPerson() {
        let person = CGRect(x: 0.15, y: 0.10, width: 0.30, height: 0.80)
        let head = CGPoint(x: 0.30, y: 0.87)
        let hips = CGPoint(x: 0.31, y: 0.48)
        XCTAssertTrue(PersonImageGeometry.matches(head: head, hips: hips, person: person))
        XCTAssertFalse(PersonImageGeometry.matches(head: head, hips: CGPoint(x: 0.50, y: 0.48), person: person))
        XCTAssertFalse(PersonImageGeometry.matches(head: CGPoint(x: 0.53, y: 0.86), hips: hips, person: person))
    }

    func testRotationMapsRawCameraToPortraitVisionAndBack() {
        let raw = CGPoint(x: 0.25, y: 0.375)
        let portrait = PersonImageGeometry.rotateAndFlip(raw)
        XCTAssertEqual(portrait, CGPoint(x: 0.625, y: 0.75))
        XCTAssertEqual(PersonImageGeometry.rotateAndFlip(portrait), raw)
    }

    func testAutomaticFilterRejectsBodySwapsAndTeleportsUntilSettled() {
        let first = UUID()
        let second = UUID()
        var filter = StableBodySelection()
        for i in 0..<5 {
            XCTAssertEqual(filter.admit(sample(first, Double(i) * 0.035)), i == 4)
        }
        XCTAssertFalse(filter.admit(sample(first, 0.18, x: 1.1)))
        XCTAssertFalse(filter.admit(sample(second, 0.20, x: 1.1)))
        XCTAssertTrue(filter.admit(sample(first, 0.22, x: 0.03)))
        for i in 0..<5 {
            XCTAssertEqual(filter.admit(sample(second, 0.26 + Double(i) * 0.035, x: 1.1)), i == 4)
        }
    }

    func testAcquiredLockRejectsAnotherAnchorEvenAfterADropout() {
        let selected = UUID()
        let bystander = UUID()
        var filter = StableBodySelection()
        for i in 0..<5 {
            XCTAssertEqual(filter.admit(sample(selected, Double(i) * 0.035), lockToFirstBody: true), i == 4)
        }
        XCTAssertFalse(filter.admit(nil))
        for i in 0..<10 {
            XCTAssertFalse(filter.admit(sample(bystander, 0.3 + Double(i) * 0.035), lockToFirstBody: true))
        }
        for i in 0..<5 {
            XCTAssertEqual(filter.admit(sample(selected, 1 + Double(i) * 0.035), lockToFirstBody: true), i == 4)
        }
    }

    private func sample(_ id: UUID, _ time: TimeInterval, x: Float = 0) -> StableBodySelection.Sample {
        StableBodySelection.Sample(identifier: id, timestamp: time, position: [x, 0, -3], scale: 1)
    }
}
