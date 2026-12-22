import LocalAuthentication
import RemoteClientCore
import RemoteProtocol
import SwiftUI

/// A manual gesture belongs to one visible screen and one authenticated session.
@MainActor @Observable
final class ScreenControl {
    private let remote = SystemController.shared
    private var task: Task<Void, Never>?
    private var phase = ScenePhase.inactive
    private var activation: UnlockActivation?
    private var context: LAContext?
    private var lastUnlock: ContinuousClock.Instant?
    private(set) var showProgress = false
    var notice: String?
    var busy: Bool { task != nil }

    func cancel(_ reason: String = "navigation") {
        guard let task, !task.isCancelled else { return }
        UnlockDiagnostics.record("screen action cancelled: \(reason)")
        task.cancel()
        context?.invalidate()
    }

    func sessionChanged() {
        cancel("session changed")
        lastUnlock = nil
    }

    func sceneChanged(_ phase: ScenePhase) {
        self.phase = phase
        if busy { UnlockDiagnostics.record("scene=\(phase) authenticating=\(activation != nil)") }
        activation?.sceneChanged(active: phase == .active)
        if phase == .background || (phase == .inactive && activation == nil) { cancel("scene \(phase)") }
    }

    func changeLock(unlock: Bool) {
        guard remote.connected, !busy, phase == .active else { return }
        let session = remote.session
        if unlock { UnlockDiagnostics.record("unlock tapped") }
        task = Task {
            defer { task = nil }
            guard current(session) else { return }
            let indicator = Task {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                guard !Task.isCancelled else { return }
                showProgress = true
            }
            defer {
                indicator.cancel()
                showProgress = false
            }

            if unlock {
                // Pairing or local setup may have changed since the last display poll.
                let state = await remote.refreshDisplay()
                guard current(session) else { return }
                UnlockDiagnostics.record("preflight status=\(state.status.rawValue) locked=\(state.screen?.locked == true) enabled=\(state.canUnlock == true)")
                if let problem = UnlockRetry.preflight(state) {
                    notice = localizedMessage(problem.summary)
                    return
                }
                guard await authenticate(session) else { return }
                guard current(session) else {
                    UnlockDiagnostics.record("unlock stopped after authentication: stale session or inactive scene")
                    return
                }
            }
            let reply = unlock ? await requestUnlock(session) : await remote.requestFromUI(.lock)
            guard let result = reply, current(session) else {
                if unlock { UnlockDiagnostics.record("unlock stopped: result no longer current") }
                return
            }
            if unlock { UnlockDiagnostics.record("unlock finished status=\(result.status.rawValue)") }
            if unlock && result.status == .completed {
                remote.recordConfirmedUnlock()
                #if os(watchOS)
                remote.message = String(localized: "Unlocked")
                #endif
                return
            }

            // Lock only acknowledges dispatch. Confirm the change without resending it.
            let lockingMac = !unlock && result.status == .sent
            let deadline = ContinuousClock.now + .seconds(2)
            while true {
                await remote.refreshDisplay()
                guard current(session) else { return }
                guard lockingMac, remote.screen?.locked != true, ContinuousClock.now < deadline else { break }
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            }
            if !lockingMac && !(unlock && remote.screen?.locked == false) {
                notice = localizedMessage(result.summary)
            }
        }
    }

    private func current(_ session: UUID) -> Bool {
        !Task.isCancelled && phase == .active && remote.connected && remote.session == session
    }

    private func authenticate(_ session: UUID) async -> Bool {
        let activation = UnlockActivation(active: phase == .active)
        let context = LAContext()
        self.activation = activation
        self.context = context
        defer {
            context.invalidate()
            self.context = nil
            self.activation = nil
        }
        do {
            UnlockDiagnostics.record("authentication started")
            let verified = try await context.evaluatePolicy(.deviceOwnerAuthentication,
                localizedReason: String(localized: "Unlock the paired Mac"))
            guard verified else {
                UnlockDiagnostics.record("authentication not verified")
                return false
            }
            UnlockDiagnostics.record("authentication verified scene=\(phase)")
        } catch {
            UnlockDiagnostics.record("authentication ended code=\((error as NSError).code) cancelled=\(Task.isCancelled)")
            if Task.isCancelled || (error as? LAError)?.code == .userCancel { return false }
            notice = error.localizedDescription
            return false
        }

        // Keep the gesture alive through the prompt's dismissal. Activation
        // resumes the original task, never a new request on a later session.
        let outcome = await activation.confirm(
            isCurrent: { session == remote.session && remote.connected },
            refresh: {
                UnlockDiagnostics.record("active again, rechecking display")
                return await remote.refreshDisplay()
            }
        )
        switch outcome {
        case .ready:
            UnlockDiagnostics.record("unlock ready to send")
            return true
        case .expired:
            UnlockDiagnostics.record("authentication expired before sending")
            notice = String(localized: "Unlock request expired before sending. Tap Unlock again.")
        case .cancelled:
            UnlockDiagnostics.record("unlock cancelled before sending")
        case .rejected(let problem):
            UnlockDiagnostics.record("display recheck rejected status=\(problem.status.rawValue)")
            notice = localizedMessage(problem.summary)
        }
        return false
    }

    private func requestUnlock(_ session: UUID) async -> MacResult? {
        await UnlockRetry.perform(
            lastConfirmed: lastUnlock,
            isCurrent: { current(session) },
            request: { action in
                if action == .unlock { UnlockDiagnostics.record("submitting unlock busy=\(remote.busy)") }
                let reply = await remote.requestFromUI(action, beforeSending: { current(session) })
                if action == .unlock { UnlockDiagnostics.record("UI unlock result=\(reply.status.rawValue)") }
                if action == .unlock, reply.status == .completed, session == remote.session {
                    lastUnlock = .now
                }
                return reply
            }
        )
    }
}

struct ScreenControlEvents: ViewModifier {
    let control: ScreenControl
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .onChange(of: phase, initial: true) { control.sceneChanged(phase) }
            .onChange(of: SystemController.shared.session) { control.sessionChanged() }
            .onDisappear { control.cancel("screen disappeared") }
            .alert("Screen Control", isPresented: Binding(get: { control.notice != nil }, set: {
                if !$0 { control.notice = nil }
            })) {
                Button("OK") { control.notice = nil }
            } message: { Text(control.notice ?? "") }
    }
}
