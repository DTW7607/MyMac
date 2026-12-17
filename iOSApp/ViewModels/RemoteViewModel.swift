import RemoteClientCore
import RemoteProtocol
import SwiftUI
import UIKit

@MainActor
@Observable
final class RemoteViewModel {
    private(set) var status: RemoteClient.Status = .stopped
    /// What the Mac's Spotlight shows; nil unless the overlay is open.
    private var spotlightResults: SpotlightResults?
    /// The list to draw: only for a non-empty query the Mac has caught up with. Keeps the
    /// last matching list while a newer one loads.
    private(set) var spotlightCard: SpotlightResults?

    private let client = SystemController.shared.client
    private let tuning = TrackpadTuning.bundled
    private let haptics = UIImpactFeedbackGenerator(style: .rigid)
    /// Bumped when the phone field must be cleared because an edit was dropped.
    private(set) var textResetCount = 0
    @ObservationIgnored private var liveText = LiveTextSync()
    private var isSpotlightOpen = false
    /// Set when the overlay closed while "go" was pending; watch-off waits for the Enter.
    private var closeAfterGo = false
    @ObservationIgnored private lazy var spotlight = SpotlightQuerySync(
        send: { [unowned self] in
            if self.isConnected { self.client.setSpotlightQuery($0) }
        },
        enter: { [unowned self] in self.client.tap(.enter) })

    var isConnected: Bool {
        if case .connected = status { return true }
        return false
    }

    var statusText: String {
        switch status {
        case .stopped: String(localized: "Off")
        case .poweredOff: String(localized: "Turn on Bluetooth")
        case .unauthorized: String(localized: "Allow Bluetooth in Settings")
        case .unsupported: String(localized: "Bluetooth not supported")
        case .scanning: String(localized: "Looking for your Mac…")
        case .connecting(let name): String(localized: "Connecting to \(name)…")
        case .securing(let name): String(localized: "Securing connection to \(name)…")
        case .failed(let message): localizedMessage(message)
        case .awaitingApproval(let name): String(localized: "Allow this iPhone on \(name)")
        case .connected(let name): name
        }
    }

    init() {
        SystemController.shared.statusChanged = { [weak self] status in
            // RemoteClient always reports on the main queue.
            MainActor.assumeIsolated {
                guard let self else { return }
                self.status = status
                if !self.isConnected {
                    self.spotlight.reset()
                    self.spotlightResults = nil
                    self.updateSpotlightCard()
                } else if self.isSpotlightOpen {
                    self.client.setSpotlightWatch(true)
                    self.spotlight.update(self.spotlight.query)
                }
                UIApplication.shared.isIdleTimerDisabled = self.isConnected && UIApplication.shared.applicationState == .active
            }
        }
        client.onTextEditDropped = { [weak self] in
            // RemoteClient always reports on the main queue.
            MainActor.assumeIsolated {
                self?.liveText.reset()
                self?.textResetCount += 1
            }
        }
        client.onSpotlightResults = { [weak self] results in
            // RemoteClient always reports on the main queue.
            MainActor.assumeIsolated {
                guard let self, self.isSpotlightOpen else { return }
                self.spotlightResults = results
                self.spotlight.snapshot(typed: results.typed)
                self.updateSpotlightCard()
            }
        }
        haptics.prepare()
    }

    /// Asks the Mac for its Spotlight results while the overlay is open.
    func setSpotlightOpen(_ isOpen: Bool) {
        if isOpen {
            closeAfterGo = false
            isSpotlightOpen = true
            if isConnected { client.setSpotlightWatch(true) }
            spotlight.open()
        } else if spotlight.isGoPending {
            closeAfterGo = true
            return
        } else {
            isSpotlightOpen = false
            spotlightResults = nil
            if isConnected { client.setSpotlightWatch(false) }
        }
        updateSpotlightCard()
    }

    func start() {
        UIApplication.shared.isIdleTimerDisabled = isConnected
        SystemController.shared.active(true)
    }

    func stop() {
        SystemController.shared.active(false)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func reconnect() {
        SystemController.shared.reconnect()
    }

    func forgetMac() {
        client.forgetMac()
    }

    func press(_ command: Command) {
        haptics.impactOccurred()
        client.send(KeyEvent(command: command, isDown: true))
    }

    func release(_ command: Command) {
        client.send(KeyEvent(command: command, isDown: false))
    }

    /// `feedback` is off while a key auto-repeats, where a buzz per press would be
    /// a continuous rumble.
    func tap(_ command: Command, feedback: Bool = true) {
        guard isConnected else { return }
        if feedback { haptics.impactOccurred() }
        client.tap(command)
    }

    func moveCursor(by translation: CGPoint, velocity: CGPoint) {
        guard isConnected else { return }
        let gain = tuning.cursor.gain(forFingerSpeed: hypot(velocity.x, velocity.y))
        client.move(dx: translation.x * gain, dy: translation.y * gain)
    }

    func scroll(by translation: CGPoint, velocity: CGPoint, phase: RemoteProtocol.ScrollPhase) {
        guard isConnected else { return }
        let delta = scrollContent(translation, fingerVelocity: velocity)
        client.scroll(dx: delta.x, dy: delta.y, phase: phase)
    }

    /// Nil when the release was too slow to coast or momentum is turned off.
    func momentum(afterReleaseAt velocity: CGPoint, fingerTravel: Double) -> ScrollMomentum? {
        guard isConnected else { return nil }
        let content = scrollContent(velocity, fingerVelocity: velocity)
        return ScrollMomentum(velocityX: content.x, velocityY: content.y, fingerTravel: fingerTravel, tuning: tuning.scroll.momentum)
    }

    /// Momentum deltas are already in Mac pixels, so no gain is applied.
    func coast(dx: Double, dy: Double, phase: RemoteProtocol.ScrollPhase) {
        client.scroll(dx: dx, dy: dy, phase: phase)
    }

    /// Finger travel in points to content travel in Mac pixels.
    private func scrollContent(_ value: CGPoint, fingerVelocity: CGPoint) -> CGPoint {
        let gain = tuning.scroll.gain.gain(forFingerSpeed: hypot(fingerVelocity.x, fingerVelocity.y))
        let sign: Double = tuning.scroll.naturalDirection ? 1 : -1
        return CGPoint(x: value.x * gain * sign, y: value.y * gain * sign)
    }

    func click(_ button: MouseButton, count: UInt8) {
        guard isConnected else { return }
        haptics.impactOccurred()
        client.click(button, count: count)
    }

    var gestures: TrackpadTuning.Gestures { tuning.gestures }

    func swipe(_ direction: SwipeDirection) {
        guard isConnected else { return }
        haptics.impactOccurred()
        client.swipe(direction)
    }

    func beginDrag() {
        guard isConnected else { return }
        haptics.impactOccurred()
        client.press(.left, isDown: true)
    }

    /// Not gated on the connection: a release must never be skipped.
    func endDrag() {
        client.press(.left, isDown: false)
    }

    /// The phone field's text changed: mirror the difference on the Mac, live.
    func textChanged(_ text: String) {
        guard isConnected else { return liveText.reset(to: text) }
        for edit in liveText.update(text) { client.sendEdit(delete: edit.delete, insert: edit.insert) }
    }

    /// Backspace in an empty phone field still deletes on the Mac.
    func emptyBackspace() {
        guard isConnected else { return }
        let edit = liveText.emptyBackspace()
        client.sendEdit(delete: edit.delete, insert: edit.insert)
    }

    /// The phone field was cleared or replaced locally; send nothing.
    func resetText() { liveText.reset() }

    /// After moving the Mac insertion point, earlier edits no longer describe
    /// the text immediately before it. Start a new local composition.
    func moveTextCursor(_ direction: Command) {
        guard [.left, .right, .up, .down].contains(direction), isConnected else { return }
        tap(direction)
        textResetCount += 1
    }

    /// Presses Return on the Mac, then clears the phone field (nothing is resent).
    func sendText() {
        tap(.enter)
        textResetCount += 1
    }

    /// Sets the Mac's Spotlight field to the overlay's query.
    func typeSpotlight(_ query: String) {
        spotlight.update(query)
        updateSpotlightCard()
    }

    /// Presses Enter once the Mac's results have settled on the query (or after a timeout).
    func goSpotlight() {
        guard !spotlight.isGoPending, spotlight.go() else { return }
        Task {
            while spotlight.isGoPending {
                try? await Task.sleep(for: .milliseconds(100))
                spotlight.tick()
            }
            if closeAfterGo { setSpotlightOpen(false) }
        }
    }

    private func updateSpotlightCard() {
        if spotlight.query.isEmpty {
            spotlightCard = nil
        } else if let results = spotlightResults, results.typed == spotlight.query {
            spotlightCard = results
        }
    }
}
