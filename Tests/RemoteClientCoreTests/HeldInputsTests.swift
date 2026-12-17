import RemoteProtocol
@testable import RemoteClientCore
import XCTest

final class HeldInputsTests: XCTestCase {
    func testParkingReleasesOnlyHeldKeysAndDragsOnce() {
        var inputs = HeldInputs()
        inputs.record(.key(KeyEvent(command: .left, isDown: true)))
        inputs.record(.key(KeyEvent(command: .left, isDown: false)))
        inputs.record(.key(KeyEvent(command: .up, isDown: true)))
        inputs.record(.pointer(.button(.left, isDown: true)))
        inputs.record(.pointer(.click(button: .right, count: 1)))
        XCTAssertEqual(inputs.releaseAll(), [.key(KeyEvent(command: .up, isDown: false)),
                                             .pointer(.button(.left, isDown: false))])
        XCTAssertTrue(inputs.releaseAll().isEmpty)
    }
}
