import RemoteProtocol

/// One successful local authentication. The system prompt can temporarily
/// deactivate the scene, and its completion can precede or follow activation.
@MainActor
public final class UnlockActivation {
    public enum Outcome: Equatable, Sendable {
        case ready
        case cancelled
        case expired
        case rejected(MacResult)
    }

    private let events = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private var active: Bool
    private var interrupted = false

    public init(active: Bool) {
        self.active = active
    }

    public func sceneChanged(active: Bool) {
        self.active = active
        if active { events.continuation.yield(()) }
        else { interrupted = true }
    }

    /// A late interruption during the status read requires a fresh active
    /// scene. Only status reads can repeat here, never an unlock request.
    public func confirm(
        timeout: Duration = .seconds(6),
        isCurrent: () -> Bool,
        refresh: () async -> MacResult
    ) async -> Outcome {
        let deadline = ContinuousClock.now + timeout
        let timer = Task {
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            events.continuation.finish()
        }
        defer {
            timer.cancel()
            events.continuation.finish()
        }
        if active { events.continuation.yield(()) }
        for await _ in events.stream {
            guard !Task.isCancelled, isCurrent() else { return .cancelled }
            guard ContinuousClock.now < deadline else { return .expired }
            guard active else { continue }
            interrupted = false
            let state = await refresh()
            guard !Task.isCancelled, isCurrent() else { return .cancelled }
            guard ContinuousClock.now < deadline else { return .expired }
            guard active, !interrupted else { continue }
            if let error = UnlockRetry.preflight(state) { return .rejected(error) }
            return .ready
        }
        return Task.isCancelled || !isCurrent() ? .cancelled : .expired
    }
}
