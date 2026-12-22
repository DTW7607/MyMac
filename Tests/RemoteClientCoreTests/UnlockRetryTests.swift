import RemoteClientCore
import RemoteProtocol
import XCTest

@MainActor
final class UnlockRetryTests: XCTestCase {
    private let cooldown = MacResult(.denied, "Please wait before trying again.")

    private final class Scenario {
        var instant = ContinuousClock.now
        var current = true
        var locked: Bool? = true
        var granted = true
        var calls: [MacAction] = []
        var unlockCount: Int { calls.filter { $0 == .unlock }.count }

        @MainActor
        func run(_ first: MacResult, previous: Duration? = nil, second: MacResult = MacResult(),
                 onCheck: () -> Void = {}, onSleep: () throws -> Void = {}) async -> MacResult? {
            await UnlockRetry.perform(
                lastConfirmed: previous.map { instant - $0 },
                isCurrent: { self.current },
                request: { action in
                    self.calls.append(action)
                    if action == .unlock { return self.unlockCount == 1 ? first : second }
                    XCTAssertEqual(action, .displayControls)
                    onCheck()
                    var state = MacResult()
                    state.screen = ScreenStatus(locked: self.locked, displayOn: true)
                    state.canUnlock = self.granted
                    return state
                },
                now: { self.instant },
                sleep: { delay in try onSleep(); self.instant += delay }
            )
        }
    }

    func testRapidRelockUsesOnlyRemainingCooldownAndChecksAgainAtDeadline() async {
        let scenario = Scenario()
        let start = scenario.instant
        let result = await scenario.run(cooldown, previous: .milliseconds(2505))
        XCTAssertEqual(result, MacResult())
        XCTAssertEqual(start.duration(to: scenario.instant), .milliseconds(7495))
        XCTAssertEqual(scenario.calls.filter { $0 == .displayControls }.count, 4)
        XCTAssertEqual(scenario.unlockCount, 2)
        XCTAssertEqual(scenario.calls.suffix(2), [.displayControls, .unlock])
    }

    func testColdStartHasOneBoundedRetryEvenIfStillCoolingDown() async {
        let scenario = Scenario()
        let start = scenario.instant
        let result = await scenario.run(cooldown, second: cooldown)
        XCTAssertEqual(result, cooldown)
        XCTAssertEqual(start.duration(to: scenario.instant), .seconds(10))
        XCTAssertEqual(scenario.unlockCount, 2)
    }

    func testAlreadyUnlockedDuringWaitStopsImmediately() async {
        let scenario = Scenario()
        scenario.locked = false
        let result = await scenario.run(cooldown)
        XCTAssertEqual(result, MacResult())
        XCTAssertEqual(scenario.calls, [.unlock, .displayControls])
    }

    func testPreflightRequiresFreshEnabledSettingAndLockedScreen() {
        var state = MacResult()
        state.canUnlock = true
        XCTAssertEqual(UnlockRetry.preflight(state)?.status, .failed)
        state.screen = ScreenStatus(locked: false, displayOn: true)
        XCTAssertEqual(UnlockRetry.preflight(state)?.reason, "Mac is not locked.")
        state.screen = ScreenStatus(locked: true, displayOn: false)
        XCTAssertNil(UnlockRetry.preflight(state))
        state.canUnlock = false
        XCTAssertEqual(UnlockRetry.preflight(state)?.reason, "Set up Remote Unlock in MyMac Settings on your Mac.")
        state.canUnlock = nil
        XCTAssertEqual(UnlockRetry.preflight(state)?.reason, "Update MyMac on both devices to use a secure connection.")
        state.reason = "Keychain access failed. Check the Mac."
        XCTAssertEqual(UnlockRetry.preflight(state)?.reason, state.reason)
        XCTAssertEqual(UnlockRetry.preflight(.disconnected), .disconnected)
    }

    func testDisabledSettingOrUnverifiedLockPreventsRetry() async {
        for unknown in [false, true] {
            let scenario = Scenario()
            if unknown { scenario.locked = nil } else { scenario.granted = false }
            let result = await scenario.run(cooldown)
            XCTAssertEqual(result?.status, unknown ? .failed : .denied)
            XCTAssertEqual(scenario.unlockCount, 1)
        }
    }

    func testCancellationAndSessionChangeDuringLastCheckStopRetry() async {
        let cancelled = Scenario()
        let result = await cancelled.run(cooldown, onSleep: { throw CancellationError() })
        XCTAssertNil(result)
        XCTAssertEqual(cancelled.calls, [.unlock])
        let changed = Scenario()
        let lost = await changed.run(cooldown, previous: .seconds(9), onCheck: { changed.current = false })
        XCTAssertNil(lost)
        XCTAssertEqual(changed.calls, [.unlock, .displayControls])
    }

    func testNoLateSubmissionAfterStalledRefresh() async {
        let scenario = Scenario()
        _ = await scenario.run(cooldown, previous: .seconds(9), onCheck: { scenario.instant += .seconds(4) })
        XCTAssertEqual(scenario.unlockCount, 1)
    }

    func testOnlyExplicitPreInputFailuresCanWait() async {
        for failure in [MacResult(.failed, "Another action is running."),
                        MacResult(.failed, "The Mac display did not wake."),
                        MacResult(.failed, "No focused password field. Show the login screen for this user on your Mac.")] {
            let scenario = Scenario()
            _ = await scenario.run(failure)
            XCTAssertEqual(scenario.unlockCount, 2)
        }
    }

    func testNeverReplaysAmbiguousFailuresOrCompletedInput() async {
        for response in [MacResult(), .unauthorized, .disconnected, MacResult(.sent),
                         MacResult(.failed, "The secure login field changed. Sign in on your Mac."),
                         MacResult(.unknown, "Please wait before trying again."),
                         MacResult(.denied, "Allow Accessibility on the Mac."),
                         MacResult(.unknown, "Mac still appears locked after submission. Check the login screen before trying again.")] {
            let scenario = Scenario()
            let result = await scenario.run(response)
            XCTAssertEqual(result, response)
            XCTAssertEqual(scenario.calls, [.unlock])
        }
    }
}
