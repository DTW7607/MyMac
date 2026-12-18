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
    private(set) var cache = SnapshotCache.latest
    // Screen readings arrive separately from the regular status stream.
    // Never reuse a persisted reading for a new connection or to enable controls.
    private var sessionLock: Bool?
    var actions: [ActionReference] = []
    private(set) var artworkCache = ShortcutArtworkCache()
    private(set) var shortcutsLoaded = false
    private(set) var shortcutsError: String?
    private var refreshingShortcuts: UUID?
    var message: String?
    var busy = false
    private var volumeUpdates = VolumeUpdates()
    private(set) var volumeError: String?
    var adjustingVolume: Bool { volumeUpdates.target != nil }
    var volumeLevel: Int { volumeUpdates.target ?? cache?.state.volume ?? 0 }
    var volumePosition: Double { volumeUpdates.position ?? Double(volumeLevel) }
    var brightnessPosition: Double { brightnessUpdates.position ?? Double(brightnessLevel) }
    private(set) var screen: ScreenStatus?
    private(set) var brightness: Int?
    private(set) var brightnessError: String?
    private(set) var canUnlock = false
    private var brightnessUpdates = VolumeUpdates()
    var brightnessLevel: Int { brightnessUpdates.target ?? brightness ?? 0 }
    var controlsBusy: Bool { busy || adjustingVolume || brightnessUpdates.target != nil }

    @ObservationIgnored var statusChanged: ((RemoteClient.Status) -> Void)?
    private(set) var session = UUID()
    private(set) var recovery = ConnectionRecovery()
    var reconnecting: Bool { !connected && recovery.mac != nil }
    private var authenticatedMac: UUID?
    var approvedMac: UUID? { connected && foreground ? authenticatedMac : nil }
    private var foreground = false
    private var started = false
    private var transitioning = false
    private var pendingMode: Bool?

    private init() {
        client.onStatus = { [weak self] value in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.recovery.update(status: value, previousMac: self.approvedMac, brightness: self.brightness)
                self.transitioning = false
                self.status = value
                if !self.connected {
                    self.authenticatedMac = nil
                    self.session = UUID()
                    self.volumeUpdates = VolumeUpdates()
                    self.volumeError = nil
                    self.screen = nil
                    self.canUnlock = false
                    self.resetBrightness()
                    self.actions = []
                    self.shortcutsLoaded = false
                    self.shortcutsError = nil
                    self.sessionLock = nil
                }
                self.statusChanged?(value)
            }
        }
        client.onPairingCode = { [weak self] code in self?.code = code }
        client.onApprovedMac = { [weak self] id in
            guard let self else { return }
            if self.recovery.mac != id { self.recovery = ConnectionRecovery() }
            self.authenticatedMac = id
            self.artworkCache.select(id)
        }
        client.onSnapshot = { [weak self] state in self?.update(state) }
    }

    var connected: Bool {
        if case .connected = status { return !transitioning }
        return false
    }

    private func update(_ state: MacSnapshot?) {
        if let state {
            guard case .connected(let name) = status else { return }
            let next = SnapshotCache(name: name, state: state, time: .now, locked: sessionLock)
            let changed = cache?.hasSameWidgetContent(as: next) != true
            cache = next
            if changed || !adjustingVolume { publishCache(reload: changed) }
        } else {
            cache = nil
            sessionLock = nil
            authenticatedMac = nil
            recovery = ConnectionRecovery()
            artworkCache.forget()
            #if os(iOS)
            preparedMac = nil
            #endif
            publishCache(reload: true)
        }
    }

    private func publishCache(reload: Bool) {
        SnapshotCache.latest = cache
        if reload { WidgetCenter.shared.reloadTimelines(ofKind: "MacStatus") }
    }

    private func updateWidgetLock(_ locked: Bool?, snapshot: MacSnapshot? = nil) {
        sessionLock = locked
        if let snapshot {
            update(snapshot)
        } else if let current = cache, current.locked != locked,
                  case .connected(let name) = status, current.name == name {
            cache = SnapshotCache(name: name, state: current.state, time: current.time, locked: locked)
            publishCache(reload: true)
        }
    }

    func active(_ enabled: Bool) {
        if !enabled {
            recovery = ConnectionRecovery()
            client.dismissSiri()
            session = UUID()
            screen = nil
            canUnlock = false
            volumeUpdates = VolumeUpdates()
            resetBrightness()
        }
        if busy { pendingMode = enabled; return }
        guard !started || foreground != enabled else { return }
        started = true
        foreground = enabled
        transitioning = true
        client.setBackground(!enabled)
    }

    func reconnect() {
        recovery = ConnectionRecovery()
        session = UUID()
        volumeUpdates = VolumeUpdates()
        resetBrightness()
        screen = nil
        canUnlock = false
        transitioning = true
        client.stop()
        client.setBackground(!foreground)
    }

    /// Foreground interactions can wait for a short read (such as a scan).
    /// Never move an unsent command across a session or foreground transition.
    func requestFromUI(_ action: MacAction, beforeSending: () -> Bool = { true }) async -> MacResult {
        let original = session
        let deadline = ContinuousClock.now + .seconds(action == .lock || action == .unlock ? 2 : 12)
        while busy && session == original && connected && foreground && pendingMode != false && !Task.isCancelled {
            guard ContinuousClock.now < deadline else { return MacResult(.failed, "Another action is running.") }
            try? await Task.sleep(for: .milliseconds(60))
        }
        guard session == original, connected, foreground, pendingMode != false, !Task.isCancelled,
              beforeSending() else {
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
        let requestSession = session
        var result = await client.perform(action)
        if action == .actions, requestSession != session || Task.isCancelled { return .disconnected }
        if action == .actions, var all = result.actions {
            var seen = Set(all.map(\.id))
            while result.truncated == true {
                guard connected, !Task.isCancelled, let cursor = all.last?.id else { return .disconnected }
                result = await client.perform(.actionPage(after: cursor))
                guard session == requestSession, !Task.isCancelled else { return .disconnected }
                guard result.status == .completed else { return result }
                guard let page = result.actions, !page.isEmpty,
                      page.allSatisfy({ seen.insert($0.id).inserted }) else {
                    return MacResult(.failed, "Actions changed. Refresh and try again.")
                }
                all.append(contentsOf: page)
            }
            result.actions = all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        if requestSession == session, connected {
            if result.status == .completed, let screen = result.screen {
                updateWidgetLock(screen.locked, snapshot: result.snapshot)
            } else if action == .lock && result.status == .sent {
                // Posting a lock event does not confirm the resulting state.
                updateWidgetLock(nil)
            } else if let state = result.snapshot {
                update(state)
            }
        }
        if let list = result.actions {
            if actions != list && (result.reason == nil || actions.isEmpty) { actions = list }
            if action == .actions && result.reason == nil && result.status == .completed {
                artworkCache.retain(Set(list.map(\.id)))
            }
        }
        return result
    }

    #if os(iOS)
    // One startup pass per trusted Mac in this app process. Re-entering
    // the foreground or returning home must not start another polling loop.
    private var preparedMac: UUID?

    func prepareShortcutsAtLaunch() async {
        guard let mac = artworkCache.mac, mac != preparedMac, connected else { return }
        let original = session
        #if DEBUG
        RemoteLog(category: "catalog").info("Checking startup catalog")
        #endif
        await refreshShortcuts()
        if shortcutsLoaded && session == original { preparedMac = mac }
    }

    /// Do not wait for a full artwork sweep to observe adds, renames and removals.
    func pollShortcutCatalog() async {
        let original = session
        var pending: ArraySlice<ActionReference> = []
        var nextSweep = ContinuousClock.now
        while !Task.isCancelled && foreground && connected && session == original {
            let previous = Set(actions.map(\.id))
            let success = await refreshCatalog(session: original)
            let nextCheck = ContinuousClock.now + .seconds(2)
            if success {
                if pending.isEmpty && nextSweep <= .now && refreshingShortcuts != original {
                    pending = ArraySlice(actions.filter { artworkCache.items[$0.id] == nil }
                        + actions.filter { artworkCache.items[$0.id] != nil })
                } else {
                    let additions = actions.filter { !previous.contains($0.id) }
                    pending.insert(contentsOf: additions, at: pending.startIndex)
                }
                // Limit each artwork slice by time rather than library size.
                // A large catalog must not delay the next membership check.
                while !pending.isEmpty && ContinuousClock.now < nextCheck && !Task.isCancelled {
                    let batch = Array(pending.prefix(4))
                    pending.removeFirst(batch.count)
                    await updateArtwork(for: batch, session: original)
                    if pending.isEmpty { nextSweep = .now + .seconds(15) }
                }
            }
            do { try await Task.sleep(until: nextCheck, clock: .continuous) } catch { return }
        }
    }

    private func refreshCatalog(session original: UUID) async -> Bool {
        let result = await requestFromUI(.actions)
        #if DEBUG
        RemoteLog(category: "catalog").info("List status=\(result.status) hasItems=\(!actions.isEmpty) cancelled=\(Task.isCancelled)")
        #endif
        guard connected, foreground, !Task.isCancelled, original == session else { return false }
        shortcutsLoaded = true
        shortcutsError = result.reason.map(localizedMessage)
        return result.status == .completed && result.reason == nil
    }

    func refreshShortcuts() async {
        let original = session
        guard refreshingShortcuts != original, foreground, connected else { return }
        refreshingShortcuts = original
        defer { if refreshingShortcuts == original { refreshingShortcuts = nil } }
        guard await refreshCatalog(session: original) else { return }
        await updateArtwork(for: actions, session: original)
    }

    private func updateArtwork(for list: [ActionReference], session original: UUID) async {
        guard let mac = artworkCache.mac else { return }
        var valid: Bool {
            connected && foreground && !Task.isCancelled && original == session
        }
        // Never reserve the BLE request slot while waiting for interactive work.
        func idle() async -> Bool {
            while valid && controlsBusy {
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return false }
            }
            return valid
        }
        for batch in artworkCache.batches(for: list) {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            guard await idle(), artworkCache.mac == mac else { return }
            let ids = batch.filter { id in actions.contains { $0.id == id } }
            guard !ids.isEmpty else { continue }
            let known = ids.map { artworkCache.items[$0]?.fingerprint ?? Data() }
            let reply = await requestFromUI(.artworkChanges(ids: ids, known: known))
            guard valid, artworkCache.mac == mac, let updates = reply.artwork else {
                #if DEBUG
                RemoteLog(category: "catalog").info("Artwork stopped status=\(reply.status) cancelled=\(Task.isCancelled)")
                #endif
                return
            }
            if !updates.isEmpty { artworkCache.merge(updates.filter { ids.contains($0.id) }) }
        }
    }
    #endif

    func editVolume(_ active: Bool) { volumeUpdates.editing(active) }
    func editBrightness(_ active: Bool) { brightnessUpdates.editing(active) }

    func adjustVolume(_ value: Double) {
        guard connected else { return }
        let old = volumeUpdates.target
        let start = volumeUpdates.move(to: value)
        if let target = volumeUpdates.target, target != old { client.preview(.volume, percent: target) }
        guard start else { return }
        volumeError = nil
        message = nil
        Task { [session] in await sendLevels(.volume, session: session) }
    }

    private func resetBrightness() {
        brightness = nil
        brightnessError = nil
        brightnessUpdates = VolumeUpdates()
    }

    func adjustBrightness(_ value: Double) {
        guard connected, brightness != nil else { return }
        let old = brightnessUpdates.target
        let start = brightnessUpdates.move(to: value)
        if let target = brightnessUpdates.target, target != old { client.preview(.brightness, percent: target) }
        guard start else { return }
        brightnessError = nil
        Task { [session] in await sendLevels(.brightness, session: session) }
    }

    /// Previews go out directly from the binding, including during an older
    /// receipt. A drag commits on release. Button and watch changes coalesce.
    private func sendLevels(_ channel: SliderChannel, session original: UUID) async {
        let updates = channel == .volume ? \SystemController.volumeUpdates : \SystemController.brightnessUpdates
        while connected, original == session, let target = self[keyPath: updates].target {
            if !self[keyPath: updates].released && !self[keyPath: updates].dragging {
                try? await Task.sleep(for: .milliseconds(50))
            }
            while connected, original == session, self[keyPath: updates].dragging || busy {
                try? await Task.sleep(for: .milliseconds(12))
            }
            guard connected, original == session else { return }
            if !self[keyPath: updates].released && target != self[keyPath: updates].target { continue }
            guard let level = self[keyPath: updates].commit() else { return }
            let result = await requestFromUI(channel == .volume ? .volume(percent: level) : .brightness(percent: level))
            guard connected, original == session else { return }
            let actual = result.status == .completed
                ? (channel == .volume ? result.snapshot?.volume : result.brightness) : nil
            if let actual {
                if channel == .brightness { brightness = actual }
            } else if channel == .volume {
                volumeError = localizedMessage(result.summary)
                message = volumeError
            } else if result == .brightnessUnavailable {
                resetBrightness()
                return
            } else {
                brightnessError = localizedMessage(result.summary)
            }
            if self[keyPath: updates].finish(actual: actual) == nil {
                if channel == .volume { publishCache(reload: false) }
                return
            }
        }
    }

    // A completed unlock already includes verification by the Mac.
    // The next display poll will supply a fresh display power reading.
    func recordConfirmedUnlock() {
        screen = ScreenStatus(locked: false, displayOn: nil)
        updateWidgetLock(false)
    }

    func refreshDisplay() async {
        let original = session
        let result = await requestFromUI(.displayControls)
        guard connected, original == session, !Task.isCancelled else { return }
        recovery = ConnectionRecovery()
        screen = result.screen
        canUnlock = result.canUnlock == true
        if brightnessUpdates.target == nil {
            brightness = result.brightness
            if brightness == nil { brightnessError = nil }
        }
    }

    func perform(_ action: MacAction) {
        Task {
            let original = session
            let response = await request(action)
            message = response.output ?? localizedMessage(response.summary)
            // The watch has no display polling loop like the phone’s home screen.
            if action == .lock && response.status == .sent {
                try? await Task.sleep(for: .milliseconds(500))
                guard session == original, connected, foreground, !controlsBusy, !Task.isCancelled else { return }
                _ = await requestFromUI(.deviceStatus)
            }
        }
    }
}
