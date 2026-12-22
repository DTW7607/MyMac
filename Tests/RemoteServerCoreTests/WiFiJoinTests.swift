import CoreWLAN
import Foundation
import RemoteProtocol
import XCTest
@testable import RemoteServerCore

final class WiFiJoinTests: XCTestCase {
    private let target = Data("Phone".utf8)
    private var connected: MacSnapshot {
        var state = MacSnapshot()
        state.wifi = true
        state.ssid = "Phone"
        return state
    }

    private final class Profile: NSObject {
        @objc let isPersonalHotspot: Bool
        init(_ value: Bool) { isPersonalHotspot = value }
    }

    func testMissingProfileHintIsNotAHotspot() {
        XCTAssertFalse(MacHardware.isPersonalHotspot(NSObject()))
        XCTAssertFalse(MacHardware.isPersonalHotspot(Profile(false)))
        XCTAssertTrue(MacHardware.isPersonalHotspot(Profile(true)))
    }

    func testTransitionAPCanUpgradeAnOpenJoinButCannotVerifyAPassword() {
        for link: CWSecurity in [.OWE, .oweTransition] {
            XCTAssertTrue(MacHardware.matchesAssociation(link, secured: false, oweTransition: true))
            XCTAssertFalse(MacHardware.matchesAssociation(link, secured: true, oweTransition: true))
            XCTAssertFalse(MacHardware.matchesAssociation(link, secured: false, oweTransition: false))
        }
        XCTAssertFalse(MacHardware.matchesAssociation(.none, secured: true, oweTransition: false))
        XCTAssertFalse(MacHardware.matchesAssociation(.unknown, secured: false, oweTransition: true))
        XCTAssertFalse(MacHardware.matchesAssociation(.wpa2Personal, secured: false, oweTransition: true))
        XCTAssertTrue(MacHardware.matchesAssociation(.wpa3Transition, secured: true, oweTransition: false))
    }

    func testBriefAssociationDoesNotConfirmAndRecoveryNeedsANewStableWindow() {
        var tick = 0
        let lost = MacHardware.confirmJoin(target: target, allowed: { true }, associated: { tick < 8 },
            snapshot: { XCTFail("Transient link"); return connected }, wait: { tick += 1 })
        XCTAssertEqual(lost.status, .unknown)
        XCTAssertNil(lost.snapshot)
        tick = 0
        let recovered = MacHardware.confirmJoin(target: target, allowed: { true }, associated: { tick != 8 },
            snapshot: { connected }, wait: { tick += 1 })
        XCTAssertEqual(tick, 19)
        XCTAssertEqual(recovered.snapshot, connected)
    }

    func testRevocationWhileReadingSnapshotSuppressesReceipt() {
        var allowed = true
        let result = MacHardware.confirmJoin(target: target, allowed: { allowed }, associated: { true },
            snapshot: { allowed = false; return connected }, wait: {})
        XCTAssertEqual(result.status, .unknown)
        XCTAssertNil(result.snapshot)
    }

    func testGateRejectsOverlappingChangesButNotReads() {
        for action: MacAction in [.joinKnown(ssid: "A"), .joinAutomatic(ssid: "B"), .join(ssid: "C", password: nil),
                                  .joinAndConfirm(ssid: "D", password: nil), .joinHotspot(name: "E"),
                                  .wifi(enabled: true), .toggleWiFi] {
            XCTAssertTrue(WiFiJoinGate.requiresReservation(action))
        }
        XCTAssertFalse(WiFiJoinGate.requiresReservation(.status))
        XCTAssertFalse(WiFiJoinGate.requiresReservation(.scanWiFiProfiles))
        let gate = WiFiJoinGate()
        XCTAssertTrue(gate.reserve())
        XCTAssertFalse(gate.reserve())
        gate.release()
        XCTAssertTrue(gate.reserve())
        gate.release()
    }

    func testHelperExitCannotSubstituteForAssociation() throws {
        for status in [0, 1] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "exit \(status)"]
            try process.run()
            process.waitUntilExit()
            let result = MacHardware.confirmJoin(target: target, allowed: { true }, associated: { false },
                snapshot: { XCTFail("Not associated"); return connected }, helper: process, wait: {})
            XCTAssertEqual(result.status, status == 0 ? .unknown : .failed)
            XCTAssertNotEqual(result, .passwordRequired)
        }
    }

    func testRunningHelperBlocksSuccessAndNewJoinsUntilExit() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["2"]
        let gate = WiFiJoinGate()
        XCTAssertTrue(gate.reserve())
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        gate.track(process)
        gate.release()
        XCTAssertFalse(gate.reserve())
        let result = MacHardware.confirmJoin(target: target, allowed: { true }, associated: { true },
            snapshot: { XCTFail("Helper still running"); return connected }, helper: process, wait: {})
        XCTAssertEqual(result.status, .unknown)
        process.waitUntilExit()
        XCTAssertTrue(gate.reserve())
        gate.release()
    }
}
