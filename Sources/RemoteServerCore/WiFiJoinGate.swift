import Foundation
import RemoteProtocol

/// Reserve before enqueueing. A second device must not leave a delayed network
/// switch behind a join that is still being confirmed on the first device.
final class WiFiJoinGate: @unchecked Sendable {
    static let shared = WiFiJoinGate()
    private let lock = NSLock()
    private var busy = false
    private var helper: Process?

    static func requiresReservation(_ action: MacAction) -> Bool {
        switch action {
        case .join, .joinKnown, .joinAutomatic, .joinAndConfirm, .joinHotspot, .wifi, .toggleWiFi: true
        default: false
        }
    }

    func reserve() -> Bool {
        lock.withLock {
            guard !busy, helper?.isRunning != true else { return false }
            helper = nil
            busy = true
            return true
        }
    }

    func track(_ process: Process) {
        lock.withLock { helper = process }
    }

    func release() {
        lock.withLock {
            // A termination request does not guarantee that the child has exited.
            if helper?.isRunning != true { helper = nil }
            busy = false
        }
    }
}
