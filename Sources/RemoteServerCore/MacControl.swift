import Foundation
import RemoteProtocol
import RemoteSecurity

/// Serializes Keychain edits, Wi-Fi operations and user actions off the Bluetooth queue.
public final class MacControl: @unchecked Sendable {
    let work = DispatchQueue(label: "remote.mac.control")
    // Previews and commits share ordering without waiting for Shortcuts,
    // Wi-Fi scans, AppleScript or the Siri response loop.
    let levels = DispatchQueue(label: "remote.mac.levels", qos: .userInteractive)
    var nextUnlock = ContinuousClock.now
    var screenSaverActive = false

    public func screenSaverChanged(active: Bool) {
        work.async { self.screenSaverActive = active }
    }

    private let siriWork = DispatchQueue(label: "remote.mac.siri")
    private let siri = SiriController.Presentation()

    func dismissSiri(_ session: UUID) {
        siriWork.async { self.siri.dismiss(session) }
    }

    private let sampling = DispatchQueue(label: "remote.mac.status")
    let vault: any SecureKeyStore

    private let shortcuts: @Sendable () throws -> [ActionReference]
    private let readArtwork: @Sendable ([UUID]) -> [ShortcutArtwork]
    private let launch: @Sendable (LocalOperation, String?) throws -> MacResult
    private var catalog: (items: [ActionReference], expires: ContinuousClock.Instant)?

    public convenience init(vault: any SecureKeyStore = KeychainSecureKeyStore(service: "com.altay.lazyremote.system.v1")) {
        self.init(vault: vault, shortcuts: LocalOperation.listShortcuts)
    }

    init(vault: any SecureKeyStore, shortcuts: @escaping @Sendable () throws -> [ActionReference],
         readArtwork: @escaping @Sendable ([UUID]) -> [ShortcutArtwork] = ShortcutIcons.read,
         launch: @escaping @Sendable (LocalOperation, String?) throws -> MacResult = { try $0.run($1) }) {
        self.vault = vault
        self.shortcuts = shortcuts
        self.readArtwork = readArtwork
        self.launch = launch
    }

    func snapshot(_ completion: @escaping @Sendable (MacSnapshot) -> Void) {
        sampling.async { completion(MacHardware.read()) }
    }

    public func local(_ action: MacAction) async -> MacResult {
        await withCheckedContinuation { continuation in
            execute(action, owner: nil, allowed: { true }) { continuation.resume(returning: $0) }
        }
    }

    func execute(_ action: MacAction, owner: UUID?, siriSession: UUID? = nil,
                 foregroundPhone: Bool = false, allowed: @escaping @Sendable () -> Bool,
                 completion reply: @escaping @Sendable (MacResult) -> Void) {
        let reserved = WiFiJoinGate.requiresReservation(action)
        guard !reserved || WiFiJoinGate.shared.reserve() else {
            work.async { reply(MacResult(.failed, "Another action is running.")) }
            return
        }
        let completion: @Sendable (MacResult) -> Void = { result in
            if reserved { WiFiJoinGate.shared.release() }
            reply(result)
        }
        let startBy = ContinuousClock.now + .seconds(10)
        let executor: DispatchQueue = switch action {
        case .openSiri, .askSiri: siriWork
        case .volume, .brightness: levels
        default: work
        }
        executor.async {
            guard ContinuousClock.now < startBy, allowed() else { completion(.unauthorized); return }
            do {
                try action.validate()
                let value: MacResult
                switch action {
                case .openSiri, .askSiri:
                    guard owner != nil, let siriSession else { completion(.unauthorized); return }
                    value = SiriController.perform(action, session: siriSession, presentation: self.siri, allowed: allowed)
                default: value = try self.apply(action, owner: owner, foregroundPhone: foregroundPhone, allowed: allowed)
                }
                if value.json.utf8.count > 3000 {
                    completion(MacResult(value.status, "Result too long. Output unavailable."))
                } else { completion(value) }
            } catch is SecureWireError {
                completion(MacResult(.failed, "Invalid or oversized input."))
            } catch is SecureError {
                completion(MacResult(.failed, "Keychain access failed. Check the Mac."))
            } catch {
                completion(MacResult(.failed, "Mac operation failed. Check permissions and settings."))
            }
        }
    }

    private func apply(_ action: MacAction, owner: UUID?, foregroundPhone: Bool, allowed: () -> Bool) throws -> MacResult {
        switch action {
        case .status: return MacResult(snapshot: MacHardware.read())
        case .detail(let field): return MacHardware.detail(field)
        case .deviceStatus:
            var result = MacResult(snapshot: MacHardware.read())
            result.screen = MacHardware.screenStatus()
            return result
        case .networkConfiguration(let ssid): return try MacHardware.details(ssid, extended: true)
        case .displayControls:
            var state = MacResult()
            state.screen = MacHardware.screenStatus()
            state.brightness = DisplayBrightness.read()
            do {
                state.canUnlock = owner == nil ? false : try unlockEnabled()
            } catch is SecureWireError {
                state.reason = "Set up Remote Unlock again in MyMac on your Mac."
            } catch {
                state.reason = "Keychain access failed. Check the Mac."
            }
            return state
        case .brightness(let percent):
            guard allowed(), let actual = DisplayBrightness.set(percent) else {
                return .brightnessUnavailable
            }
            var state = MacResult()
            state.brightness = actual
            return state
        case .openSiri, .askSiri: return .unauthorized
        case .unlock:
            return try unlock(owner: owner, allowed: allowed)
        case .shortcutArtwork(let ids), .artworkChanges(let ids, _):
            guard owner != nil else { return .unauthorized }
            let items: [ActionReference]
            if let catalog, catalog.expires > .now {
                items = catalog.items
            } else {
                items = try shortcuts()
                catalog = (items, .now + .seconds(45))
            }
            let available = Set(items.map(\.id))
            guard allowed() else { return .unauthorized }
            var result = MacResult()
            let artwork = readArtwork(ids.filter { available.contains($0) })
            #if DEBUG
            RemoteLog(category: "artwork").info(artwork.isEmpty ? "Artwork check completed without masks" : "Artwork fingerprints checked")
            #endif
            if case .artworkChanges(_, let known) = action {
                let fingerprints = Dictionary(uniqueKeysWithValues: zip(ids, known))
                result.artwork = artwork.filter { fingerprints[$0.id] != $0.fingerprint }
            } else {
                result.artwork = artwork
            }
            return result
        case .volume(let percent):
            guard let actual = MacHardware.audio(percent) else {
                return MacResult(.failed, "This audio output has no adjustable volume.")
            }
            var state = MacHardware.read()
            state.volume = actual
            return MacResult(snapshot: state)
        case .lock: return MacHardware.lock()
        case .scanWiFi, .scanWiFiProfiles:
            guard foregroundPhone, allowed() else { return .unauthorized }
            return try MacHardware.scan(includeKnown: true, includeHotspots: true,
                                        includeHotspotProfiles: action == .scanWiFiProfiles)
        case .joinHotspot(let name):
            guard foregroundPhone, allowed() else { return .unauthorized }
            return try InstantHotspot.join(name, allowed: allowed)
        case .scan, .scanKnown: return try MacHardware.scan(includeKnown: action == .scanKnown)
        case .wifi(let enabled): return try MacHardware.wifi(enabled)
        case .toggleWiFi: return try MacHardware.wifi(nil)
        case .joinAndConfirm(let ssid, let password):
            let mode: MacHardware.JoinMode = password.map { .password($0) } ?? .automatic
            return try MacHardware.join(ssid, mode: mode, useMenu: true, allowed: allowed)
        case .networkDetails(let ssid): return try MacHardware.details(ssid)
        case .knownNetworks: return try MacHardware.scan(includeKnown: true, onlyKnown: true)
        case .joinKnown(let ssid): return try MacHardware.join(ssid, mode: .known, useMenu: foregroundPhone, allowed: allowed)
        case .joinAutomatic(let ssid): return try MacHardware.join(ssid, mode: .automatic, useMenu: foregroundPhone, allowed: allowed)
        case .join(let ssid, let password):
            let mode: MacHardware.JoinMode = password.map { $0.isEmpty ? .open : .password($0) } ?? .protected
            return try MacHardware.join(ssid, mode: mode, useMenu: foregroundPhone, allowed: allowed)
        case .presets, .save, .connect, .delete:
            return MacResult(.failed, "Connect by network name instead of a Wi-Fi preset.")
        case .actions: return try page(owner: owner, after: nil)
        case .actionPage(let id): return try page(owner: owner, after: id)
        case .run(let id, let input):
            guard let owner else { return .unauthorized }
            let prior = try registered().first { $0.device == owner && $0.id == id }
            if let prior, prior.kind != .shortcut {
                guard allowed() else { return .unauthorized }
                return try launch(prior, input)
            }
            // Keep old device-specific shortcut IDs usable without requiring a grant.
            let target = prior.flatMap { UUID(uuidString: $0.target) } ?? id
            guard try shortcuts().contains(where: { $0.id == target }) else { return .unauthorized }
            let item = try LocalOperation(name: "Shortcut", device: owner, kind: .shortcut,
                                          target: target.uuidString, defaultInput: nil,
                                          acceptsInput: true, returnsOutput: true)
            guard allowed() else { return .unauthorized }
            return try launch(prior ?? item, input)
        }
    }

    private func page(owner: UUID?, after: UUID?) throws -> MacResult {
        guard let owner else { return .unauthorized }
        let scripts = try registered().filter { $0.device == owner && $0.kind != .shortcut }.map(\.reference)
        let items: [ActionReference]
        if after != nil, let catalog, catalog.expires > .now {
            items = catalog.items
        } else {
            do { items = try shortcuts() }
            catch {
                if scripts.isEmpty || after != nil {
                    return MacResult(.failed, "Could not read shortcuts. Check permissions.")
                }
                var fallback = MacResult(.completed, "Could not read shortcuts. Check permissions.")
                fallback.actions = scripts
                return fallback
            }
            catalog = (items, .now + .seconds(45))
        }
        let all = (scripts + items).sorted { $0.id.uuidString < $1.id.uuidString }
        let start: Int
        if let after {
            guard let index = all.firstIndex(where: { $0.id == after }) else {
                return MacResult(.failed, "Actions changed. Refresh and try again.")
            }
            start = index + 1
        } else { start = 0 }
        var result = MacResult()
        result.actions = []
        for item in all.dropFirst(start) {
            result.actions?.append(item)
            if result.json.utf8.count > 2900 {
                result.actions?.removeLast()
                result.truncated = true
                break
            }
        }
        return result
    }

    private func registered() throws -> [LocalOperation] {
        guard let data = try vault.load("operations") else { return [] }
        return try JSONDecoder().decode([LocalOperation].self, from: data)
    }

    public func operations() async throws -> [LocalOperation] {
        try await withCheckedThrowingContinuation { continuation in
            work.async { continuation.resume(with: Result { try self.registered().filter { $0.kind != .shortcut } }) }
        }
    }

    public func configure(_ operation: LocalOperation, remove: Bool = false) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            work.async {
                continuation.resume(with: Result {
                    var items = try self.registered()
                    items.removeAll { $0.id == operation.id }
                    if !remove {
                        guard operation.kind != .shortcut,
                              items.filter({ $0.device == operation.device && $0.kind != .shortcut }).count < 12,
                              !items.contains(where: { $0.kind != .shortcut && $0.device == operation.device && $0.name == operation.name })
                        else { throw SecureWireError.malformed }
                        items.append(operation)
                    }
                    try self.vault.save(JSONEncoder().encode(items), account: "operations")
                })
            }
        }
    }
}
