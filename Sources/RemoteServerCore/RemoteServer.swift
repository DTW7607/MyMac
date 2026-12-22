import CoreBluetooth
import Foundation
import RemoteProtocol
import RemoteSecurity

/// Access only on the Bluetooth queue. Replacement refreshes the deadline.
struct SliderPreviews {
    private var slots: [SliderChannel: (job: UUID, percent: Int, deadline: ContinuousClock.Instant)] = [:]

    mutating func offer(_ channel: SliderChannel, percent: Int, now: ContinuousClock.Instant = .now) -> UUID? {
        let pending = slots[channel]?.job
        let id = pending ?? UUID()
        slots[channel] = (id, percent, now + .milliseconds(100))
        return pending == nil ? id : nil
    }

    mutating func take(_ channel: SliderChannel, job: UUID, now: ContinuousClock.Instant = .now) -> Int? {
        guard let slot = slots[channel], slot.job == job else { return nil }
        slots[channel] = nil
        return now < slot.deadline ? slot.percent : nil
    }

    mutating func cancel(_ channel: SliderChannel) { slots[channel] = nil }
}

public final class RemoteServer: NSObject, @unchecked Sendable {
    public enum Status: Sendable, Equatable {
        case stopped
        case advertising
        case poweredOff
        case unauthorized
        case unsupported
        case failed(String)
    }

    public var onSlider: (@MainActor @Sendable (SliderChannel, Int) -> Void)?
    public var onStatus: ((Status) -> Void)?
    public var onEvent: ((KeyEvent) -> Void)?
    public var onDevices: (([PairedDevice]) -> Void)?

    public enum TrustResetResult: Sendable, Equatable {
        case succeeded
        case failed(String)
    }

    public var onTrustReset: ((TrustResetResult) -> Void)?
    private(set) var trustResetBlocked = false
    private var resettingTrust = false

    private final class Peer {
        let central: CBCentral
        let pendingID = UUID()
        let created = ProcessInfo.processInfo.systemUptime
        var lastActive = ProcessInfo.processInfo.systemUptime
        var handshake: SecureHandshake?
        var session: SecureSession?
        var publicKey: Data?
        var name: String?
        var trustedID: UUID?
        var profile: ControlIdentity?
        var automation = false
        var code: String?
        var lastRequest: UInt64 = 0
        var executing = false
        var siriSession: UUID?
        var previews = SliderPreviews()
        var snapshot: MacSnapshot?
        var lastSnapshotAt: TimeInterval = 0
        var approved = false
        var closing = false
        var pendingSince: TimeInterval?
        var controlAssembler = SecureFrameAssembler()
        var inputAssembler = SecureFrameAssembler()
        var controlStarted: TimeInterval?
        var controlUpdated: TimeInterval?
        var inputStarted: TimeInterval?
        var inputUpdated: TimeInterval?
        var notifications: [Data] = []
        var notificationBytes = 0
        var notificationProgress: TimeInterval?
        var frameCounter: UInt64 = 0
        var held = Set<Command>()
        var heldButtons = Set<MouseButton>()
        var watchesSpotlight = false
        var sentSpotlight = SpotlightSnapshot.empty

        init(central: CBCentral) {
            self.central = central
        }
    }

    private let queue = DispatchQueue(label: "remote.server")
    private let log = RemoteLog(category: "server")
    private let serviceName: String?

    // Re-read on every publication, including a service restart after a rename.
    static func advertisingName(override: String?, computerName: String?) -> String {
        for candidate in [override, computerName] {
            guard let candidate else { continue }
            let name = candidate.components(separatedBy: .controlCharacters)
                .joined().trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return name }
        }
        return RemoteService.defaultName
    }

    public var advertisingName: String {
        Self.advertisingName(override: serviceName, computerName: MacHardware.computerName)
    }

    public let system: MacControl
    private var readingStatus = false
    private let injector = KeyInjector()
    private let pointer = PointerInjector()
    private let trust: PeerTrustStore
    private let spotlightQueue = DispatchQueue(label: "remote.server.spotlight")
    private let spotlightReader = SpotlightReader()
    private var spotlightTimer: DispatchSourceTimer?
    private var spotlightReading = false
    /// Latest-wins slot for tag 12: at most one write running and one waiting.
    private var pendingQuery: String?
    private var queryWriting = false
    private var deniedKeys = Set<Data>()
    private var deniedIDs = Set<UUID>()
    private var manager: CBPeripheralManager?
    private var control: CBMutableCharacteristic?
    private var peers: [UUID: Peer] = [:]
    private var timer: DispatchSourceTimer?
    private var isRunning = false
    private var lastStatus: Status = .stopped
    private var statusBeforeTrustFailure: Status?

    public init(
        serviceName: String? = nil,
        keyStore: (any SecureKeyStore)? = nil,
        systemStore: (any SecureKeyStore)? = nil
    ) {
        self.serviceName = serviceName
        let namespace = RemoteService.isolated ? Bundle.main.bundleIdentifier : "com.altay.lazyremote"
        guard let namespace, !namespace.isEmpty else { preconditionFailure("Missing Mac bundle identifier") }
        self.trust = PeerTrustStore(store: keyStore ?? KeychainSecureKeyStore(
            service: namespace + ".server.security"
        ))
        self.system = MacControl(vault: systemStore ?? KeychainSecureKeyStore(service: namespace + ".system.v1"))
        super.init()
    }

    public func start() {
        queue.async { [self] in
            guard self.manager == nil else {
                self.log.info("start ignored: already running")
                return
            }
            self.log.info("start resetBlocked=\(self.trustResetBlocked)")
            self.isRunning = true
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + 1, repeating: 1)
            timer.setEventHandler { [weak self] in self?.expirePeers() }
            self.timer = timer
            timer.resume()
            self.manager = CBPeripheralManager(delegate: self, queue: self.queue)
        }
    }

    public func stop() {
        queue.async {
            self.log.info("stop peers=\(self.peers.count)")
            self.isRunning = false
            self.timer?.cancel()
            self.timer = nil
            self.clearPeers()
            self.spotlightTimer?.cancel()
            self.spotlightTimer = nil
            self.pendingQuery = nil
            self.manager?.stopAdvertising()
            self.manager?.removeAllServices()
            self.manager = nil
            self.control = nil
            self.report(.stopped)
            self.reportDevices()
        }
    }

    public func approve(_ id: UUID) {
        queue.async {
            guard !self.trustResetBlocked,
                  let peer = self.peers.values.first(where: { $0.pendingID == id }),
                  !peer.closing, !peer.approved, peer.session != nil,
                  let publicKey = peer.publicKey, let name = peer.name
            else {
                self.log.error("approve ignored pending=\(RemoteLog.id(id)) resetBlocked=\(self.trustResetBlocked) found=\(self.peers.values.contains { $0.pendingID == id })")
                return
            }
            guard let pendingSince = peer.pendingSince,
                ProcessInfo.processInfo.systemUptime - pendingSince < 300
            else {
                self.fail(peer, message: "Device approval expired. Reconnect the device.")
                return
            }
            do {
                let trusted = try self.trust.approve(
                    publicKey: publicKey, name: name, transportID: peer.central.identifier, profile: peer.profile
                )
                self.deniedKeys.remove(publicKey)
                self.deniedIDs.remove(trusted.id)
                peer.trustedID = trusted.id
                peer.approved = true
                peer.pendingSince = nil
                try self.send(.approved, to: peer)
                self.log.info("approved phone=\(RemoteLog.id(peer.central.identifier)) trusted=\(RemoteLog.id(trusted.id))")
                self.reportDevices()
            } catch {
                self.log.error("approve failed phone=\(RemoteLog.id(peer.central.identifier)): \(RemoteLog.describe(error))")
                self.fail(peer, message: "Could not securely approve the device. Reconnect and try again.")
            }
        }
    }

    public func forget(_ id: UUID) {
        queue.async {
            self.deniedIDs.insert(id)
            var affected = self.peers.values.filter { $0.trustedID == id || $0.pendingID == id }
            var deletionFailed = false
            do {
                if let trusted = try self.trust.peers().first(where: { $0.id == id }) {
                    self.deniedKeys.insert(trusted.publicKey)
                    affected = self.peers.values.filter {
                        $0.publicKey == trusted.publicKey || $0.trustedID == id || $0.pendingID == id
                    }
                }
                try self.trust.forget(id)
            } catch {
                self.log.error("forget \(RemoteLog.id(id)) failed: \(RemoteLog.describe(error))")
                deletionFailed = true
            }
            self.log.info("forget \(RemoteLog.id(id)) affectedPeers=\(affected.count) persisted=\(!deletionFailed)")
            for peer in affected {
                if let publicKey = peer.publicKey { self.deniedKeys.insert(publicKey) }
                peer.approved = false
                peer.watchesSpotlight = false
                self.pendingQuery = nil
                peer.closing = true
                peer.controlAssembler.reset()
                peer.inputAssembler.reset()
                self.releaseHeld(peer)
                do {
                    if peer.session != nil {
                        try self.send(.revoked, to: peer)
                    } else {
                        self.drop(peer)
                    }
                } catch {
                    self.drop(peer)
                }
            }
            self.updateSpotlightPolling()
            if deletionFailed {
                self.report(.failed("Could not remove saved trust. The device is blocked for this run; retry Forget."))
            }
            self.reportDevices()
        }
    }

    public func forgetAll() {
        queue.async {
            guard !self.resettingTrust else { return }
            self.resettingTrust = true
            self.trustResetBlocked = true
            let affected = Array(self.peers.values)
            self.log.info("forgetAll revoking peers=\(affected.count)")
            for peer in affected { peer.closing = true }
            for peer in affected {
                peer.approved = false
                peer.watchesSpotlight = false
                self.pendingQuery = nil
                peer.pendingSince = nil
                peer.handshake = nil
                peer.controlAssembler.reset()
                peer.inputAssembler.reset()
                peer.controlStarted = nil
                peer.controlUpdated = nil
                peer.inputStarted = nil
                peer.inputUpdated = nil
                self.releaseHeld(peer)
                do {
                    if peer.session != nil {
                        try self.send(.revoked, to: peer)
                    } else {
                        self.drop(peer)
                    }
                } catch {
                    self.drop(peer)
                }
            }
            self.updateSpotlightPolling()
            let removed = Result { try self.trust.forgetAll() }
            // A running unlock rechecks this queue. Never block it waiting for the vault.
            self.system.revokeUnlock { cleared in
                self.queue.async {
                    self.finishReset(removed.flatMap { cleared })
                }
            }
        }
    }

    private func finishReset(_ reset: Result<Void, Error>) {
        resettingTrust = false
        let result: TrustResetResult
        switch reset {
        case .success:
            deniedKeys.removeAll()
            deniedIDs.removeAll()
            trustResetBlocked = false
            if let status = statusBeforeTrustFailure { report(status) }
            log.info("forgetAll succeeded")
            result = .succeeded
        case .failure(let error):
            log.error("forgetAll failed; approvals blocked: \(RemoteLog.describe(error))")
            result = .failed("Could not reset saved trust. Access is blocked for this run. Retry Forget All Devices; saved approvals may return after restarting the app.")
        }
        reportDevices()
        DispatchQueue.main.async { self.onTrustReset?(result) }
    }

    private func publish() {
        guard let manager, isRunning else { return }
        log.info("publishing service")
        let input = CBMutableCharacteristic(
            type: RemoteService.secureInputUUID,
            properties: [.write, .writeWithoutResponse], value: nil, permissions: [.writeable]
        )
        let control = CBMutableCharacteristic(
            type: RemoteService.secureControlUUID,
            properties: [.write, .notify], value: nil, permissions: [.writeable]
        )
        let service = CBMutableService(type: RemoteService.uuid, primary: true)
        // A constant capability marker. All commands still require encrypted control records.
        let marker = CBMutableCharacteristic(type: RemoteService.systemV1, properties: .read,
                                             value: Data([1]), permissions: .readable)
        let profileScan = CBMutableCharacteristic(type: RemoteService.profileScan, properties: .read,
                                                  value: Data([1]), permissions: .readable)
        let native = CBMutableCharacteristic(type: RemoteService.nativeControls, properties: .read,
                                             value: Data([1]), permissions: .readable)
        let details = CBMutableCharacteristic(type: RemoteService.networkDetails, properties: .read,
                                              value: Data([1]), permissions: .readable)
        let shortcuts = CBMutableCharacteristic(type: RemoteService.shortcutControls, properties: .read,
                                                 value: Data([1]), permissions: .readable)
        let extendedDetails = CBMutableCharacteristic(type: RemoteService.extendedDetails, properties: .read,
                                                   value: Data([1]), permissions: .readable)
        let interactive = CBMutableCharacteristic(type: RemoteService.interactiveControls, properties: .read,
                                                   value: Data([1]), permissions: .readable)
        let hotspots = CBMutableCharacteristic(type: RemoteService.instantHotspot, properties: .read,
                                               value: Data([1]), permissions: .readable)
        let hotspotProfiles = CBMutableCharacteristic(type: RemoteService.hotspotProfiles, properties: .read,
                                                      value: Data([1]), permissions: .readable)
        let dismiss = CBMutableCharacteristic(type: RemoteService.siriDismiss, properties: .read,
                                              value: Data([1]), permissions: .readable)
        let siri = CBMutableCharacteristic(type: RemoteService.siriText, properties: .read,
                                             value: Data([1]), permissions: .readable)
        let preview = CBMutableCharacteristic(type: RemoteService.levelPreview, properties: .read,
                                               value: Data([1]), permissions: .readable)
        service.characteristics = [control, input, marker, profileScan, native, details, extendedDetails, interactive, siri, preview, dismiss, hotspots, shortcuts, hotspotProfiles]
        self.control = control
        manager.removeAllServices()
        manager.add(service)
        reportDevices()
    }

    private func enqueue(_ data: Data, kind: SecureFrameKind, to peer: Peer) throws {
        guard peer.frameCounter < UInt64.max else { throw SecureError.sequenceExhausted }
        let frames = try SecureFrame.fragment(
            data, kind: kind, id: peer.frameCounter, mtu: peer.central.maximumUpdateValueLength
        )
        let bytes = frames.reduce(0) { $0 + $1.count }
        guard peer.notificationBytes + bytes <= 8192 * 2,
              peer.notifications.count + frames.count <= 2048
        else { throw SecureError.oversizedMessage }
        peer.frameCounter += 1
        if peer.notifications.isEmpty {
            peer.notificationProgress = ProcessInfo.processInfo.systemUptime
        }
        peer.notifications.append(contentsOf: frames)
        peer.notificationBytes += bytes
        drain(peer)
    }

    private func send(_ message: SecureMessage, to peer: Peer) throws {
        guard var session = peer.session else { throw SecureError.wrongPhase }
        let record = try session.seal(message.encoded(), lane: .serverControl)
        peer.session = session
        try enqueue(record, kind: .encryptedControl, to: peer)
    }

    private func drain(_ peer: Peer) {
        guard let manager, let control else { return }
        while let frame = peer.notifications.first {
            guard manager.updateValue(frame, for: control, onSubscribedCentrals: [peer.central]) else {
                return
            }
            peer.notificationBytes -= frame.count
            peer.notifications.removeFirst()
            peer.notificationProgress = ProcessInfo.processInfo.systemUptime
        }
        peer.notificationProgress = nil
        if peer.closing { drop(peer) }
    }

    private func receive(_ value: Data, input: Bool, from peer: Peer) throws {
        guard !trustResetBlocked, !peer.closing, !input || (peer.approved && peer.profile?.scope != .watch && !peer.automation) else { throw SecureError.wrongPhase }
        let now = ProcessInfo.processInfo.systemUptime
        peer.lastActive = now
        let complete: (kind: SecureFrameKind, id: UInt64, data: Data)?
        if input {
            complete = try peer.inputAssembler.accept(value, now: now)
            peer.inputStarted = complete == nil ? (peer.inputStarted ?? now) : nil
            peer.inputUpdated = complete == nil ? now : nil
        } else {
            complete = try peer.controlAssembler.accept(value, now: now)
            peer.controlStarted = complete == nil ? (peer.controlStarted ?? now) : nil
            peer.controlUpdated = complete == nil ? now : nil
        }
        guard let complete else { return }
        if input {
            guard complete.kind == .encryptedInput, var session = peer.session else {
                throw SecureError.wrongPhase
            }
            let message = try SecureInputDecoder.decode(complete.data, session: &session, approved: peer.approved)
            peer.session = session
            switch message {
            case .levelPreview(let channel, let percent):
                guard peer.profile?.scope == .phone, peer.trustedID != nil else { throw SecureError.wrongPhase }
                preview(channel, percent: percent, from: peer)
            case .key(let event):
                accept(event, from: peer)
            case .pointer(.swipe(let direction)):
                injector.switchSpace(direction)
            case .pointer(.button(let button, let isDown)):
                accept(button, isDown: isDown, from: peer)
            case .pointer(let event):
                pointer.post(event, holding: heldButton)
            case .text(let id, let value):
                injector.type(value)
                try send(.textResult(id: id, success: true), to: peer)
            case .textEdit(let delete, let insert):
                injector.edit(delete: delete, insert: insert)
            case .spotlightQuery(let query):
                if peer.watchesSpotlight {
                    pendingQuery = query
                    writeQuery()
                }
            default:
                throw SecureError.wrongPhase
            }
            return
        }
        switch complete.kind {
        case .clientHello:
            guard peer.handshake == nil, peer.session == nil, peer.publicKey == nil else {
                throw SecureError.wrongPhase
            }
            let pinned = try trust.peer(for: peer.central.identifier)
            log.info("clientHello phone=\(RemoteLog.id(peer.central.identifier)) pinnedPhone=\(pinned != nil)")
            let serverKey = try trust.identity()
            peer.automation = complete.data.starts(with: [2, 4])
            if peer.automation {
                guard let pinned, pinned.scope == .phone, pinned.automationKey != nil,
                      !deniedIDs.contains(pinned.id), !deniedKeys.contains(pinned.publicKey)
                else { throw SecureError.identityChanged }
                peer.trustedID = pinned.id
            }
            let handshake = SecureHandshake(
                identity: serverKey, role: .server,
                pinnedPeer: peer.automation ? pinned?.automationKey : pinned?.publicKey,
                automation: peer.automation
            )
            let reply = try handshake.receiveClientHello(complete.data)
            peer.handshake = handshake
            peer.publicKey = handshake.peerPublicKey
            if let key = peer.publicKey {
                peer.code = pairingCode(client: key, server: serverKey.publicKey.rawRepresentation)
            }
            try enqueue(reply, kind: .serverHello, to: peer)
        case .clientFinish:
            guard let handshake = peer.handshake, peer.session == nil else {
                throw SecureError.wrongPhase
            }
            let reply = try handshake.receiveClientFinish(complete.data)
            log.info("clientFinish verified phone=\(RemoteLog.id(peer.central.identifier))")
            peer.session = try handshake.takeSession()
            peer.handshake = nil
            try enqueue(reply, kind: .encryptedControl, to: peer)
        case .encryptedControl:
            guard var session = peer.session, let publicKey = peer.publicKey else {
                throw SecureError.wrongPhase
            }
            let message = try SecureMessage(wire: session.open(complete.data, lane: .clientControl))
            peer.session = session
            if peer.name != nil {
                guard peer.approved else { throw SecureError.wrongPhase }
                if case .request(let id, let action) = message {
                    try dispatch(id, action: action, from: peer)
                    return
                }
                if message == .dismissSiri {
                    guard !peer.automation, peer.profile?.scope == .phone, peer.trustedID != nil
                    else { throw SecureError.wrongPhase }
                    endSiri(peer)
                    return
                }
                guard !peer.automation, peer.profile?.scope != .watch,
                      case .spotlightWatch(let isOn) = message else { throw SecureError.wrongPhase }
                peer.watchesSpotlight = isOn
                if !isOn { pendingQuery = nil }
                peer.sentSpotlight = .empty
                updateSpotlightPolling()
                return
            }
            let name: String
            switch message {
            case .name(let value) where !peer.automation:
                name = value
            case .identify(let profile) where (profile.scope == .automation) == peer.automation:
                name = profile.name
                peer.profile = profile
            default: throw SecureError.wrongPhase
            }
            peer.name = name
            if peer.automation {
                guard let owner = try trust.peer(for: peer.central.identifier),
                      owner.id == peer.trustedID, owner.automationKey == publicKey,
                      !deniedIDs.contains(owner.id), !deniedKeys.contains(owner.publicKey)
                else { throw SecureError.identityChanged }
                peer.approved = true
                try send(.approved, to: peer)
                reportDevices()
                return
            }
            let known = try trust.peer(publicKey: publicKey)
            if let known, known.scope != nil {
                guard known.scope == peer.profile?.scope, known.automationKey == peer.profile?.automationKey
                else { throw SecureError.identityChanged }
            }
            let phone = RemoteLog.id(peer.central.identifier)
            if let trusted = known, trusted.scope == peer.profile?.scope,
               !deniedKeys.contains(publicKey), !deniedIDs.contains(trusted.id) {
                let updated = try trust.approve(
                    publicKey: publicKey, name: name, transportID: peer.central.identifier, profile: peer.profile
                )
                peer.trustedID = updated.id
                peer.approved = true
                log.info("name received phone=\(phone) name=\(name); auto-approved trusted=\(RemoteLog.id(updated.id))")
                try send(.approved, to: peer)
            } else {
                log.info("name received phone=\(phone) name=\(name); pending approval known=\(known != nil) denied=\(deniedKeys.contains(publicKey))")
                peer.pendingSince = now
                try send(.pending, to: peer)
            }
            reportDevices()
        default:
            throw SecureError.wrongPhase
        }
    }

    /// One pending sample per peer and slider. Read only when the work queue
    /// is ready, and discard it if trust or the authenticated session changed.
    private func preview(_ channel: SliderChannel, percent: Int, from peer: Peer) {
        let transport = peer.central.identifier
        let token = peer.pendingID
        guard let job = peer.previews.offer(channel, percent: percent) else { return }
        system.levels.async { [weak self] in
            guard let self else { return }
            let sample: Int? = self.queue.sync {
                guard let current = self.peers[transport], current.pendingID == token,
                      let value = current.previews.take(channel, job: job),
                      let owner = current.trustedID, current.approved, !current.closing,
                      !self.trustResetBlocked, !self.deniedIDs.contains(owner)
                else { return nil }
                return value
            }
            if let sample, MacHardware.preview(channel, percent: sample) != nil {
                DispatchQueue.main.async { self.onSlider?(channel, sample) }
            }
        }
    }

    private func accept(_ event: KeyEvent, from peer: Peer) {
        if event.isDown {
            peer.held.insert(event.command)
            injector.post(event)
        } else {
            guard peer.held.remove(event.command) != nil else { return }
            if !peers.values.contains(where: { $0.approved && $0.held.contains(event.command) }) {
                injector.post(event)
            }
        }
        DispatchQueue.main.async { self.onEvent?(event) }
    }

    private func accept(_ button: MouseButton, isDown: Bool, from peer: Peer) {
        if isDown {
            peer.heldButtons.insert(button)
            pointer.post(.button(button, isDown: true))
        } else {
            guard peer.heldButtons.remove(button) != nil else { return }
            if !peers.values.contains(where: { $0.approved && $0.heldButtons.contains(button) }) {
                pointer.post(.button(button, isDown: false))
            }
        }
    }

    private var heldButton: MouseButton? {
        let held = peers.values.filter(\.approved).reduce(into: Set<MouseButton>()) {
            $0.formUnion($1.heldButtons)
        }
        return held.contains(.left) ? .left : held.first
    }

    private func releaseHeld(_ peer: Peer) {
        let held = peer.held
        peer.held.removeAll()
        for command in held {
            if !peers.values.contains(where: { $0 !== peer && $0.approved && $0.held.contains(command) }) {
                injector.post(KeyEvent(command: command, isDown: false))
            }
        }
        let buttons = peer.heldButtons
        peer.heldButtons.removeAll()
        for button in buttons {
            if !peers.values.contains(where: { $0 !== peer && $0.approved && $0.heldButtons.contains(button) }) {
                pointer.post(.button(button, isDown: false))
            }
        }
    }

    private func endSiri(_ peer: Peer) {
        guard let session = peer.siriSession else { return }
        peer.siriSession = nil
        system.dismissSiri(session)
    }

    private func drop(_ peer: Peer) {
        let now = ProcessInfo.processInfo.systemUptime
        log.info("drop phone=\(RemoteLog.id(peer.central.identifier)) approved=\(peer.approved) closing=\(peer.closing) "
            + "durationMs=\(Int((now - peer.created) * 1000)) lastWriteMs=\(Int((now - peer.lastActive) * 1000)) "
            + "executing=\(peer.executing) siri=\(peer.siriSession != nil) queuedNotifications=\(peer.notifications.count)")
        endSiri(peer)
        releaseHeld(peer)
        peers.removeValue(forKey: peer.central.identifier)
        peer.session = nil
        peer.handshake = nil
        peer.controlAssembler.reset()
        peer.inputAssembler.reset()
        peer.notifications.removeAll()
        peer.notificationBytes = 0
        peer.watchesSpotlight = false
        pendingQuery = nil
        updateSpotlightPolling()
    }

    /// Polls only while an approved peer watches; the timer is cancelled otherwise.
    private func updateSpotlightPolling() {
        let watching = peers.values.contains { $0.watchesSpotlight && $0.approved && !$0.closing }
        if !watching {
            spotlightTimer?.cancel()
            spotlightTimer = nil
        } else if spotlightTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: 0.2)
            timer.setEventHandler { [weak self] in self?.pollSpotlight() }
            spotlightTimer = timer
            timer.resume()
        }
    }

    private func writeQuery() {
        guard !queryWriting, let query = pendingQuery else { return }
        pendingQuery = nil
        queryWriting = true
        spotlightQueue.async {
            let ok = self.spotlightReader.setQuery(query)
            self.queue.async {
                if !ok { self.log.error("spotlight query dropped: search field not found") }
                self.queryWriting = false
                self.writeQuery()
            }
        }
    }

    private func pollSpotlight() {
        guard !spotlightReading else { return }
        spotlightReading = true
        spotlightQueue.async {
            let snapshot = self.spotlightReader.read()
            self.queue.async {
                self.spotlightReading = false
                self.deliver(snapshot)
            }
        }
    }

    /// Skips a peer whose queue is busy and leaves its sent state alone, so newer data is retried next tick.
    private func deliver(_ snapshot: SpotlightSnapshot) {
        for peer in Array(peers.values)
        where peer.watchesSpotlight && peer.approved && !peer.closing
            && peer.notifications.isEmpty && peer.sentSpotlight != snapshot {
            do {
                try send(.spotlightResults(typed: snapshot.typed, titles: snapshot.titles), to: peer)
                peer.sentSpotlight = snapshot
            } catch {
                log.error("spotlight send failed phone=\(RemoteLog.id(peer.central.identifier)): \(RemoteLog.describe(error))")
                fail(peer)
            }
        }
    }

    private func clearPeers() {
        for peer in Array(peers.values) { drop(peer) }
    }

    private func fail(_ peer: Peer, message: String = "Secure connection failed. Reconnect the device and try again.") {
        log.error("fail phone=\(RemoteLog.id(peer.central.identifier)) handshake=\(peer.handshake != nil) session=\(peer.session != nil) named=\(peer.name != nil): \(message)")
        drop(peer)
        report(.failed(message))
        reportDevices()
    }

    private func dispatch(_ id: UInt64, action: MacAction, from peer: Peer) throws {
        guard let scope = peer.profile?.scope, let owner = peer.trustedID, id > peer.lastRequest
        else { throw SecureError.wrongPhase }
        peer.lastRequest = id
        guard action.permitted(for: scope) else {
            try send(.result(id: id, value: .unauthorized), to: peer)
            return
        }
        guard !peer.executing else {
            try send(.result(id: id, value: MacResult(.failed, "Busy")), to: peer)
            return
        }
        // A release is a barrier. A new gesture must get its own job after
        // the commit, never replace an old sample queued before that commit.
        switch action {
        case .volume: peer.previews.cancel(.volume)
        case .brightness: peer.previews.cancel(.brightness)
        default: break
        }
        peer.executing = true
        let transport = peer.central.identifier
        let token = peer.pendingID
        let siriSession: UUID?
        switch action {
        case .openSiri, .askSiri:
            if peer.siriSession == nil { peer.siriSession = UUID() }
            siriSession = peer.siriSession
        default: siriSession = nil
        }
        let expires = ProcessInfo.processInfo.systemUptime + 10
        system.execute(action, owner: owner, siriSession: siriSession, foregroundPhone: scope == .phone,
                       allowed: { [weak self] in
            guard let self else { return false }
            return self.queue.sync {
                guard let current = self.peers[transport] else { return false }
                return current.pendingID == token && current.approved && !current.closing
                    && !self.trustResetBlocked && !self.deniedIDs.contains(owner)
                    && (siriSession.map { current.siriSession == $0 }
                        ?? (ProcessInfo.processInfo.systemUptime < expires))
            }
        }) { [weak self] result in
            guard let self else { return }
            // Delivered from the same serial queue as previews. Match the
            // indicator to the exact readback even if a preview was dropped.
            if scope == .phone && result.status == .completed {
                switch action {
                case .volume:
                    if let actual = result.snapshot?.volume {
                        DispatchQueue.main.async { self.onSlider?(.volume, actual) }
                    }
                case .brightness:
                    if let actual = result.brightness {
                        DispatchQueue.main.async { self.onSlider?(.brightness, actual) }
                    }
                default: break
                }
            }
            self.queue.async {
                guard let current = self.peers[transport], current.pendingID == token,
                      current.approved, !current.closing else { return }
                current.executing = false
                do { try self.send(.result(id: id, value: result), to: current) }
                catch { self.fail(current) }
            }
        }
    }

    private func pollSystem() {
        guard !readingStatus, peers.values.contains(where: { $0.approved && $0.profile != nil }) else { return }
        readingStatus = true
        system.snapshot { [weak self] state in
            guard let self else { return }
            self.queue.async {
                self.readingStatus = false
                let now = ProcessInfo.processInfo.systemUptime
                for peer in Array(self.peers.values)
                where peer.approved && !peer.closing && peer.profile != nil && !peer.executing
                    && peer.notifications.isEmpty && (peer.snapshot != state || now - peer.lastSnapshotAt >= 300) {
                    do {
                        try self.send(.snapshot(state), to: peer)
                        peer.snapshot = state
                        peer.lastSnapshotAt = now
                    } catch { self.fail(peer) }
                }
            }
        }
    }

    private func expirePeers() {
        pollSystem()
        let now = ProcessInfo.processInfo.systemUptime
        for peer in Array(peers.values) {
            let controlExpired = peer.controlUpdated.map { now - $0 >= 10 } == true
                || peer.controlStarted.map { now - $0 >= 30 } == true
            let inputExpired = peer.inputUpdated.map { now - $0 >= 10 } == true
                || peer.inputStarted.map { now - $0 >= 30 } == true
            let handshakeExpired = peer.name == nil && (now - peer.lastActive >= 10 || now - peer.created >= 30)
            let pendingExpired = peer.pendingSince.map { now - $0 >= 300 } == true
            let notificationExpired = peer.notificationProgress.map { now - $0 >= 10 } == true
            if controlExpired || inputExpired || handshakeExpired || pendingExpired || notificationExpired {
                log.error("expire phone=\(RemoteLog.id(peer.central.identifier)) control=\(controlExpired) input=\(inputExpired) handshake=\(handshakeExpired) pending=\(pendingExpired) notification=\(notificationExpired)")
                fail(peer, message: "Secure connection timed out. Reconnect the device.")
            }
        }
    }

    private func report(_ status: Status) {
        log.info("status \(status)")
        lastStatus = status
        statusBeforeTrustFailure = nil
        DispatchQueue.main.async { self.onStatus?(status) }
    }

    private func reportDevices() {
        var devices: [PairedDevice] = []
        do {
            devices = try (trustResetBlocked ? [] : trust.peers()).map { trusted in
                PairedDevice(
                    id: trusted.id, name: trusted.name, isApproved: true,
                    isConnected: peers.values.contains { $0.trustedID == trusted.id && $0.approved && $0.session != nil }, scope: trusted.scope
                )
            }
        } catch {
            log.error("reading saved trust failed: \(RemoteLog.describe(error))")
            let recoveryStatus = statusBeforeTrustFailure ?? lastStatus
            report(.failed("Could not read saved device trust. New connections require secure approval."))
            statusBeforeTrustFailure = recoveryStatus
        }
        devices += peers.values.compactMap { peer in
            guard !peer.approved, !peer.closing, peer.session != nil, let name = peer.name else { return nil }
            return PairedDevice(id: peer.pendingID, name: name, isApproved: false, isConnected: false,
                                scope: peer.profile?.scope, code: peer.code)
        }
        devices.sort { ($0.isApproved ? 1 : 0, $0.name) < ($1.isApproved ? 1 : 0, $1.name) }
        let snapshot = devices
        DispatchQueue.main.async { self.onDevices?(snapshot) }
    }
}

extension RemoteServer: CBPeripheralManagerDelegate {
    public func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        guard manager === peripheral, isRunning else { return }
        log.info("peripheral state=\(RemoteLog.describe(peripheral.state)) peers=\(peers.count)")
        if peripheral.state != .poweredOn {
            clearPeers()
            control = nil
            reportDevices()
        }
        switch peripheral.state {
        case .poweredOn: publish()
        case .poweredOff: report(.poweredOff)
        case .unauthorized: report(.unauthorized)
        case .unsupported: report(.unsupported)
        default: break
        }
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        guard manager === peripheral, isRunning else { return }
        guard error == nil else {
            log.error("add service failed: \(RemoteLog.describe(error))")
            clearPeers()
            report(.failed("Could not publish the secure Bluetooth service."))
            reportDevices()
            return
        }
        peripheral.startAdvertising([
            CBAdvertisementDataServiceUUIDsKey: [RemoteService.uuid],
            CBAdvertisementDataLocalNameKey: advertisingName,
        ])
    }

    public func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        guard manager === peripheral, isRunning else { return }
        if error != nil {
            log.error("advertising failed: \(RemoteLog.describe(error))")
            clearPeers()
            report(.failed("Could not advertise the secure Bluetooth service."))
            reportDevices()
        } else {
            report(.advertising)
        }
    }

    public func peripheralManager(
        _ peripheral: CBPeripheralManager,
        central: CBCentral,
        didSubscribeTo characteristic: CBCharacteristic
    ) {
        guard manager === peripheral, isRunning, characteristic === control else { return }
        let phone = RemoteLog.id(central.identifier)
        guard peers[central.identifier] == nil else {
            log.error("subscribe ignored phone=\(phone): previous connection still open closing=\(peers[central.identifier]?.closing == true)")
            return
        }
        guard peers.count < 8 else {
            log.error("subscribe refused phone=\(phone): too many connections")
            report(.failed("Too many Bluetooth connections. Disconnect a device and try again."))
            return
        }
        log.info("subscribed phone=\(phone) mtu=\(central.maximumUpdateValueLength) peers=\(peers.count + 1)")
        peers[central.identifier] = Peer(central: central)
    }

    public func peripheralManager(
        _ peripheral: CBPeripheralManager,
        central: CBCentral,
        didUnsubscribeFrom characteristic: CBCharacteristic
    ) {
        guard manager === peripheral, characteristic === control else { return }
        log.info("unsubscribed phone=\(RemoteLog.id(central.identifier)) known=\(peers[central.identifier] != nil)")
        if let peer = peers[central.identifier] { drop(peer) }
        reportDevices()
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        peripheral.respond(to: request, withResult: .requestNotSupported)
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        guard let first = requests.first else { return }
        var result = CBATTError.Code.success
        for request in requests {
            guard manager === peripheral, isRunning,
                  request.characteristic.uuid == RemoteService.secureControlUUID
                    || request.characteristic.uuid == RemoteService.secureInputUUID
            else {
                log.error("write rejected phone=\(RemoteLog.id(request.central.identifier)): unsupported characteristic or not running=\(isRunning)")
                result = .requestNotSupported
                if let peer = peers[request.central.identifier] { fail(peer) }
                break
            }
            guard let peer = peers[request.central.identifier], !peer.closing else {
                log.error("write rejected phone=\(RemoteLog.id(request.central.identifier)): \(peers[request.central.identifier] == nil ? "not subscribed" : "connection closing")")
                result = .insufficientAuthorization
                break
            }
            do {
                guard request.offset == 0, let value = request.value else { throw SecureError.malformedMessage }
                try receive(value, input: request.characteristic.uuid == RemoteService.secureInputUUID, from: peer)
            } catch {
                log.error("receive failed phone=\(RemoteLog.id(peer.central.identifier)) input=\(request.characteristic.uuid == RemoteService.secureInputUUID) resetBlocked=\(trustResetBlocked): \(RemoteLog.describe(error))")
                result = .insufficientAuthorization
                fail(peer)
                break
            }
        }
        peripheral.respond(to: first, withResult: result)
    }

    public func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        guard manager === peripheral, isRunning else { return }
        for peer in Array(peers.values) { drain(peer) }
        reportDevices()
    }
}
