import RemoteClientCore
import XCTest

final class VolumeUpdatesTests: XCTestCase {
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
