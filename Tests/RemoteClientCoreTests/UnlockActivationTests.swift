import RemoteClientCore
import RemoteProtocol
import XCTest

@MainActor
final class UnlockActivationTests: XCTestCase {
    private func display(locked: Bool = true, enabled: Bool = true) -> MacResult {
        var result = MacResult()
        result.screen = ScreenStatus(locked: locked, displayOn: true)
        result.canUnlock = enabled
        return result
    }

    func testActivationAfterOldOneSecondLimitSubmitsOnlyOnce() async {
        let activation = UnlockActivation(active: false)
        var actions: [MacAction] = []
        let delayed = Task {
            try await Task.sleep(for: .milliseconds(1100))
            XCTAssertTrue(actions.isEmpty)
            activation.sceneChanged(active: true)
            activation.sceneChanged(active: true)
        }
        let outcome = await activation.confirm(isCurrent: { true }) {
            actions.append(.displayControls)
            return display()
        }
        XCTAssertEqual(outcome, .ready)
        if outcome == .ready {
            _ = await UnlockRetry.perform(lastConfirmed: nil, isCurrent: { true }) { action in
                actions.append(action)
                return MacResult()
            }
        }
        _ = await delayed.result
        XCTAssertEqual(actions, [.displayControls, .unlock])
    }

    func testActivationBeforeAuthenticationReturnsDoesNotMissEvent() async {
        let activation = UnlockActivation(active: true)
        activation.sceneChanged(active: false)
        activation.sceneChanged(active: true)
        let outcome = await activation.confirm(isCurrent: { true }) { display() }
        XCTAssertEqual(outcome, .ready)
    }

    func testInterruptionDuringRefreshDiscardsStaleStatus() async {
        let activation = UnlockActivation(active: true)
        var reads = 0
        let outcome = await activation.confirm(isCurrent: { true }) {
            reads += 1
            if reads == 1 {
                activation.sceneChanged(active: false)
                activation.sceneChanged(active: true)
                return display()
            }
            return display(enabled: false)
        }
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(outcome, .rejected(MacResult(.denied, "Set up Remote Unlock in MyMac Settings on your Mac.")))
    }

    func testCancellationWhileInactiveStopsWaitingAndLateActivationDoesNothing() async {
        let activation = UnlockActivation(active: false)
        let task = Task {
            await activation.confirm(isCurrent: { true }) {
                XCTFail("A cancelled gesture must not refresh or unlock")
                return display()
            }
        }
        await Task.yield()
        task.cancel()
        let outcome = await task.value
        activation.sceneChanged(active: true)
        XCTAssertEqual(outcome, .cancelled)
    }

    func testChangedSessionOrUnlockedScreenPreventsSubmission() async {
        var current = true
        let changed = await UnlockActivation(active: true).confirm(isCurrent: { current }) {
            current = false
            return display()
        }
        XCTAssertEqual(changed, .cancelled)
        let unlocked = await UnlockActivation(active: true).confirm(isCurrent: { true }) {
            display(locked: false)
        }
        XCTAssertEqual(unlocked, .rejected(MacResult(.failed, "Mac is not locked.")))
    }

    func testNoActivationExpiresWithoutSubmitting() async {
        let activation = UnlockActivation(active: false)
        let outcome = await activation.confirm(timeout: .milliseconds(20), isCurrent: { true }) {
            XCTFail("Inactive scenes cannot proceed")
            return display()
        }
        XCTAssertEqual(outcome, .expired)
    }
}
