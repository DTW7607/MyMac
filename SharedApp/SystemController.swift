import Foundation
import Observation
import RemoteProtocol
import RemoteClientCore
import WidgetKit

@MainActor @Observable
final class SystemController {
    static let shared = SystemController()
    let client = RemoteClient()
    var status: RemoteClient.Status = .stopped
    var code: String?
    var cache = SnapshotCache.latest
    var actions: [ActionReference] = []
    var message: String?
    var busy = false
    private var volumeUpdates = VolumeUpdates()
    private(set) var volumeError: String?
    var adjustingVolume: Bool { volumeUpdates.target != nil }
    var volumeLevel: Int { volumeUpdates.target ?? cache?.state.volume ?? 0 }
    var controlsBusy: Bool { busy || adjustingVolume }

    @ObservationIgnored var statusChanged: ((RemoteClient.Status) -> Void)?
    private var session = UUID()
    private var foreground = false
    private var started = false
    private var transitioning = false
    private var pendingMode: Bool?

    private init() {
        client.onStatus = { [weak self] value in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.transitioning = false
                self.status = value
                if !self.connected {
                    self.session = UUID()
                    self.volumeUpdates = VolumeUpdates()
                    self.volumeError = nil
                    self.actions = []
                    if self.cache?.onlineUntil != nil {
                        self.cache?.onlineUntil = nil
                        self.publishCache()
                    }
                }
                self.statusChanged?(value)
            }
        }
        client.onPairingCode = { [weak self] code in self?.code = code }
        client.onSnapshot = { [weak self] state in self?.update(state) }
    }

    var connected: Bool {
        if case .connected = status { return !transitioning }
        return false
    }

    private func update(_ state: MacSnapshot?) {
        if let state {
            guard case .connected(let name) = status else { return }
            cache = SnapshotCache.received(name: name, state: state)
        } else { cache = nil }
        // Dragging can produce several snapshots per second. Publish the
        // settled level to WidgetKit once the last write completes.
        if state != nil && adjustingVolume { return }
        publishCache()
    }

    private func publishCache() {
        SnapshotCache.latest = cache
        WidgetCenter.shared.reloadTimelines(ofKind: "MacStatus")
    }

    func active(_ enabled: Bool) {
        if !enabled { session = UUID() }
        if busy { pendingMode = enabled; return }
        guard !started || foreground != enabled else { return }
        started = true
        foreground = enabled
        transitioning = true
        client.setBackground(!enabled)
    }

    func reconnect() {
        session = UUID()
        transitioning = true
        client.stop()
        client.setBackground(!foreground)
    }

    /// Foreground interactions can wait for a short read (such as a scan).
    /// Never move an unsent command across a session or foreground transition.
    func requestFromUI(_ action: MacAction) async -> MacResult {
        let original = session
        let deadline = ContinuousClock.now + .seconds(action == .lock ? 2 : 12)
        while busy && session == original && connected && foreground && pendingMode != false && !Task.isCancelled {
            guard ContinuousClock.now < deadline else { return MacResult(.failed, "Another action is running.") }
            try? await Task.sleep(for: .milliseconds(60))
        }
        guard session == original, connected, foreground, pendingMode != false, !Task.isCancelled else {
            return MacResult(.failed, "Cancelled before sending.")
        }
        return await request(action)
    }

    /// Shortcut execution has its own connection deadline. This never queues an
    /// operation for a later foreground launch and never retries a submitted job.
    func request(_ action: MacAction) async -> MacResult {
        guard !busy else { return MacResult(.failed, "Another action is running.") }
        if !started {
            active(false)
        } else if !foreground, !transitioning, case .failed = status {
            // A new explicit request can start a fresh pinned session. Never
            // carry over the previous command or relax pairing requirements.
            reconnect()
        }
        busy = true
        defer {
            busy = false
            if let mode = pendingMode {
                pendingMode = nil
                active(mode)
            }
        }
        #if os(iOS)
        if !foreground { await client.prepareForAutomation() }
        #endif
        let deadline = ContinuousClock.now + .seconds(12)
        while !connected {
            if !transitioning {
                switch status {
                case .unauthorized, .awaitingApproval: return .unauthorized
                case .failed(let error): return MacResult(.failed, error)
                case .poweredOff: return MacResult(.failed, "Bluetooth is off.")
                case .unsupported: return MacResult(.failed, "Bluetooth is not supported.")
                default: break
                }
            }
            guard ContinuousClock.now < deadline, !Task.isCancelled else {
                return MacResult(.failed, "Mac unavailable. Action not sent.")
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard !Task.isCancelled else { return MacResult(.failed, "Cancelled before sending.") }
        var result = await client.perform(action)
        if action == .actions, var all = result.actions {
            var seen = Set(all.map(\.id))
            while result.truncated == true {
                guard connected, !Task.isCancelled, let cursor = all.last?.id else { return .disconnected }
                result = await client.perform(.actionPage(after: cursor))
                guard result.status == .completed else { return result }
                guard let page = result.actions, !page.isEmpty,
                      page.allSatisfy({ seen.insert($0.id).inserted }) else {
                    return MacResult(.failed, "Actions changed. Refresh and try again.")
                }
                all.append(contentsOf: page)
            }
            result.actions = all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        if let state = result.snapshot { update(state) }
        if let list = result.actions { actions = list }
        return result
    }

    /// Publishing a result must not disable a slider during its own gesture.
    /// Keep BLE requests serial and never send a queued value on a new session.
    func adjustVolume(_ value: Double) {
        guard connected, (0...100).contains(value) else { return }
        guard let first = volumeUpdates.change(to: Int(value.rounded())) else { return }
        volumeError = nil
        message = nil
        Task {
            var next: Int? = first
            while let level = next, connected, volumeUpdates.target != nil {
                let result = await requestFromUI(.volume(percent: level))
                guard connected, adjustingVolume else { break }
                let actual = result.status == .completed ? result.snapshot?.volume : nil
                next = volumeUpdates.finish(actual: actual)
                if actual == nil {
                    volumeError = localizedMessage(result.summary)
                    message = volumeError
                }
            }
            volumeUpdates = VolumeUpdates()
            if connected { publishCache() }
        }
    }

    func perform(_ action: MacAction) {
        Task {
            let response = await request(action)
            message = response.output ?? localizedMessage(response.summary)
        }
    }
}
