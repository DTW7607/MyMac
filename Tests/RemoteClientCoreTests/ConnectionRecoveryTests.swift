import Foundation
import RemoteClientCore
import XCTest

final class ConnectionRecoveryTests: XCTestCase {
    func testOnlyPreviouslyConnectedMacKeepsPresentationThroughScanAndHandshake() {
        let mac = UUID()
        var recovery = ConnectionRecovery()
        recovery.update(status: .connecting("Mac"), previousMac: nil, brightness: nil)
        XCTAssertNil(recovery.mac)
        recovery.update(status: .connecting("Mac"), previousMac: mac, brightness: 43)
        for status in [RemoteClient.Status.scanning, .connecting("Mac"), .securing("Mac"), .connected("Mac")] {
            recovery.update(status: status, previousMac: nil, brightness: nil)
            XCTAssertEqual(recovery.mac, mac)
            XCTAssertEqual(recovery.brightness, 43)
        }
        // The next drop can precede the first display readback.
        recovery.update(status: .connecting("Mac"), previousMac: mac, brightness: nil)
        XCTAssertEqual(recovery.brightness, 43)
    }

    func testTerminalStatesAndPairingDiscardPresentation() {
        for status in [RemoteClient.Status.stopped, .failed("error"), .awaitingApproval("Mac"),
                       .poweredOff, .unauthorized, .unsupported] {
            var recovery = ConnectionRecovery()
            recovery.update(status: .connecting("Mac"), previousMac: UUID(), brightness: 50)
            recovery.update(status: status, previousMac: nil, brightness: nil)
            XCTAssertNil(recovery.mac)
            XCTAssertNil(recovery.brightness)
        }
    }
}
