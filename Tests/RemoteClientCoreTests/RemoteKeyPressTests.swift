import CoreGraphics
import RemoteClientCore
import XCTest

final class RemoteKeyPressTests: XCTestCase {
    private let start = CGPoint(x: 20, y: 30)

    func testTapCommitsOnceOnLift() {
        var key = RemoteKeyPress()
        key.begin(at: start)
        XCTAssertNil(key.move(to: CGPoint(x: 22, y: 33), inside: true))
        XCTAssertEqual(key.lift(at: start, inside: true), .tap)
        XCTAssertNil(key.lift(at: start, inside: true))
        XCTAssertNil(key.hold())
    }

    func testSwipeWithinWideKeyNeverTapsEvenAfterReversing() {
        var key = RemoteKeyPress()
        key.begin(at: start)
        XCTAssertNil(key.move(to: CGPoint(x: 34, y: 30), inside: true))
        XCTAssertFalse(key.isActive)
        XCTAssertNil(key.move(to: start, inside: true))
        XCTAssertNil(key.hold())
        XCTAssertNil(key.lift(at: start, inside: true))
    }

    func testFastSwipeAndNavigationCancellationHaveNoSideEffects() {
        var key = RemoteKeyPress()
        key.begin(at: start)
        XCTAssertNil(key.lift(at: CGPoint(x: 150, y: 30), inside: true))
        key.begin(at: start)
        XCTAssertNil(key.cancel())
        XCTAssertNil(key.lift(at: start, inside: true))
        key.begin(at: start)
        XCTAssertNil(key.lift(at: start, inside: false))
    }

    func testLongPressReleasesExactlyOnceWithoutAnExtraTap() {
        for ending in 0...2 {
            var key = RemoteKeyPress()
            key.begin(at: start)
            XCTAssertEqual(key.hold(), .beginHold)
            XCTAssertNil(key.hold())
            switch ending {
            case 0: XCTAssertEqual(key.lift(at: start, inside: true), .endHold)
            case 1: XCTAssertEqual(key.cancel(), .endHold)
            default: XCTAssertEqual(key.move(to: CGPoint(x: 45, y: 30), inside: true), .endHold)
            }
            XCTAssertNil(key.cancel())
            XCTAssertNil(key.lift(at: start, inside: true))
            XCTAssertFalse(key.isActive)
        }
    }
}
