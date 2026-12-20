import RemoteProtocol

/// One foreground gesture. Only explicit pre-input failures can be retried.
/// A lost receipt or a focus change could mean some input already reached the Mac.
@MainActor
public enum UnlockRetry {
    private static let cooldown: Duration = .seconds(10)

    /// Only a fresh, positive reading can start local authentication.
    public static func preflight(_ state: MacResult) -> MacResult? {
        guard state.status == .completed else { return state }
        guard let locked = state.screen?.locked else {
            return MacResult(.failed, "Could not confirm the Mac screen lock state.")
        }
        guard locked else { return MacResult(.failed, "Mac is not locked.") }
        guard let enabled = state.canUnlock else {
            return MacResult(.failed, state.reason ?? "Update MyMac on both devices to use a secure connection.")
        }
        guard enabled else {
            return MacResult(.denied, "Set up Remote Unlock in MyMac Settings on your Mac.")
        }
        return nil
    }

    public static func perform(
        lastConfirmed: ContinuousClock.Instant?,
        isCurrent: () -> Bool,
        request: (MacAction) async -> MacResult,
        now: () -> ContinuousClock.Instant = { .now },
        sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async -> MacResult? {
        guard !Task.isCancelled, isCurrent() else { return nil }
        let first = await request(.unlock)
        guard !Task.isCancelled, isCurrent() else { return nil }

        let start = now()
        let deadline: ContinuousClock.Instant
        switch (first.status, first.reason) {
        case (.denied, "Please wait before trying again."):
            // The Mac reports no remaining time. The previous success was
            // received after the Mac started its cooldown, so this is conservative.
            let next = (lastConfirmed ?? start) + cooldown
            deadline = next > start ? next : start + cooldown
        case (.failed, "Another action is running."):
            deadline = start + .seconds(1)
        case (.failed, "The Mac display did not wake."),
             (.failed, "No focused password field. Show the login screen for this user on your Mac."):
            deadline = start + cooldown
        default:
            return first
        }

        while true {
            let remaining = now().duration(to: deadline)
            if remaining > .zero {
                do { try await sleep(min(remaining, .seconds(2))) }
                catch { return nil }
            }
            guard !Task.isCancelled, isCurrent() else { return nil }
            let checking = now()

            // Never retry using cached display state, or after a long stall.
            let status = await request(.displayControls)
            guard !Task.isCancelled, isCurrent() else { return nil }
            guard status.status == .completed else { return status }
            if status.screen?.locked == false { return MacResult() }
            if let problem = preflight(status) { return problem }
            if checking >= deadline {
                guard now() <= deadline + .seconds(2) else { return first }
                return await request(.unlock)
            }
        }
    }
}
