import RemoteClientCore
import XCTest

final class VolumeUpdatesTests: XCTestCase {
    func testReversalWhilePreviousReleaseIsInFlight() {
        var updates = VolumeUpdates()
        updates.editing(true)
        XCTAssertTrue(updates.move(to: 81))
        updates.editing(false)
        XCTAssertTrue(updates.released)
        XCTAssertEqual(updates.commit(), 81)
        updates.editing(true)
        XCTAssertFalse(updates.move(to: 18))
        XCTAssertEqual(updates.finish(actual: 81), 18)
        XCTAssertTrue(updates.dragging)
        XCTAssertFalse(updates.released)
        updates.editing(false)
        XCTAssertEqual(updates.commit(), 18)
        XCTAssertNil(updates.finish(actual: 18))
        XCTAssertNil(updates.position)
    }

    func testContinuousPositionAndFinalCommit() {
        var updates = VolumeUpdates()
        XCTAssertFalse(updates.move(to: .nan))
        XCTAssertTrue(updates.move(to: 30.05))
        XCTAssertFalse(updates.move(to: 30.35))
        XCTAssertEqual(updates.position, 30.35)
        XCTAssertFalse(updates.move(to: 44.7))
        XCTAssertEqual(updates.commit(), 45)
        XCTAssertFalse(updates.move(to: 36.2))
        XCTAssertEqual(updates.finish(actual: 45), 36)
        XCTAssertEqual(updates.commit(), 36)
        XCTAssertNil(updates.finish(actual: 36))
        XCTAssertNil(updates.position)
    }

    func testFirstChangeSendsImmediatelyAndOnlyLatestPositionFollows() {
        var updates = VolumeUpdates()
        XCTAssertEqual(updates.change(to: 1), 1)
        for level in 2...100 { XCTAssertNil(updates.change(to: level)) }
        XCTAssertEqual(updates.target, 100)
        XCTAssertEqual(updates.finish(actual: 1), 100)
        XCTAssertNil(updates.finish(actual: 99))
        XCTAssertNil(updates.target)
    }

    func testReversingBeforeReceiptCancelsIntermediateWrite() {
        var updates = VolumeUpdates()
        XCTAssertEqual(updates.change(to: 42), 42)
        XCTAssertNil(updates.change(to: 78))
        XCTAssertNil(updates.change(to: 42))
        XCTAssertNil(updates.finish(actual: 42))
        XCTAssertNil(updates.target)
    }

    func testFailureDropsPendingPositionsAndNewGestureStartsClean() {
        var updates = VolumeUpdates()
        XCTAssertNil(updates.change(to: 101))
        XCTAssertEqual(updates.change(to: 0), 0)
        XCTAssertNil(updates.change(to: 61))
        XCTAssertNil(updates.finish(actual: nil))
        XCTAssertNil(updates.target)
        XCTAssertEqual(updates.change(to: 17), 17)
        XCTAssertNil(updates.change(to: 18))
        XCTAssertNil(updates.finish(actual: 18))
    }
}
