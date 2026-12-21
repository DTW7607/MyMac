import CoreBluetooth
import Foundation
import RemoteProtocol
import RemoteSecurity

#if os(iOS)
import UIKit
#endif

public final class RemoteClient: NSObject, @unchecked Sendable {
    public enum Status: Sendable, Equatable {
        case stopped
        case poweredOff
        case unauthorized
        case unsupported
        case scanning
        case connecting(String)
        case securing(String)
        case awaitingApproval(String)
        case connected(String)
        case failed(String)
    }

    /// Called on the main queue.
    public var onStatus: ((Status) -> Void)?
    /// Called on the main queue when a `sendEdit` was dropped (queue full); the caller must re-baseline.
    public var onTextEditDropped: (() -> Void)?

    /// Called on the main queue with what the Mac's Spotlight shows, while watching.
    public var onSpotlightResults: ((SpotlightResults) -> Void)?

    public var onApprovedMac: (@MainActor @Sendable (UUID) -> Void)?
    public var onSnapshot: (@MainActor @Sendable (MacSnapshot?) -> Void)?
    public var onPairingCode: (@MainActor @Sendable (String?) -> Void)?
    private let automation = AutomationStore()
    private var background = false
    // A ready foreground session may continue receiving snapshots. It is
    // never used to submit background actions or to establish new trust.
    private var parkedPhone = false
    private var heldInputs = HeldInputs()
    private var watchingSpotlight = false
    private var systemAvailable = false
    private var instantHotspot = false
    private var hotspotProfiles = false
    private var nativeControls = false
    private var canReadNetworkDetails = false
    private var levelPreview = false
    private var previewWindows: [SliderChannel: (id: UUID, latest: Int?)] = [:]
    private var siriActive = false
    private var siriDismiss = false
    private var siriText = false
    private var interactiveControls = false
    private var shortcutControls = false
    private var extendedDetails = false
    private var canScanProfiles = false
    private var ownKey: Data?
    private var pending: (id: UInt64, callback: @Sendable (MacResult) -> Void)?
    private var scope: DeviceScope {
        #if os(watchOS)
        return .watch
        #else
        return background ? .automation : .phone
        #endif
    }

    /// Called by the app lifecycle, never by the widget. Only an enrolled device
    /// can initiate a background connection. A background request never pairs.
    public func setBackground(_ enabled: Bool) {
        queue.async {
            if self.background != enabled {
                #if os(watchOS)
                // The watch has one identity. Preserve an authenticated session on wrist down.
                if self.stage == .ready, let peripheral = self.peripheral {
                    self.background = enabled
                    self.report(.connected(Self.describe(peripheral)))
                    return
                }
                #elseif os(iOS)
                if self.stage == .ready, let peripheral = self.peripheral,
                   self.systemAvailable && (enabled || self.parkedPhone) {
                    if enabled {
                        self.previewWindows.removeAll()
                        for release in self.heldInputs.releaseAll() { self.enqueueInput(release) }
                        if self.watchingSpotlight {
                            do {
                                try self.enqueue(.message(.spotlightWatch(false)), control: true, type: .withResponse)
                                self.watchingSpotlight = false
                                self.pump()
                            } catch { self.failSecurity(error) }
                        }
                        guard self.stage == .ready else { return }
                    }
                    self.parkedPhone = enabled
                    self.background = enabled
                    self.log.info(enabled ? "parked authenticated phone" : "resumed authenticated phone")
                    self.report(.connected(Self.describe(peripheral)))
                    return
                }
                #endif
                self.stopOnQueue()
                self.background = enabled
            }
            self.startOnQueue()
        }
    }

    /// Only a real background action needs the separately pinned identity.
    /// The main queue observes .stopped before the caller checks readiness.
    public func prepareForAutomation() async {
        await withCheckedContinuation { continuation in
            queue.async {
                if self.parkedPhone {
                    self.stopOnQueue()
                    self.startOnQueue()
                }
                DispatchQueue.main.async { continuation.resume() }
            }
        }
    }

    public func perform(_ action: MacAction) async -> MacResult {
        await withCheckedContinuation { continuation in
            queue.async {
                if action == .unlock {
                    UnlockDiagnostics.record("BLE request stage=\(self.stage) scope=\(self.scope) background=\(self.background) pending=\(self.pending != nil)")
                }
                guard self.stage == .ready else {
                    continuation.resume(returning: MacResult(.failed, "Mac is not connected."))
                    return
                }
                guard !self.parkedPhone, action.permitted(for: self.scope),
                      !(self.background && action == .unlock) else {
                    continuation.resume(returning: .unauthorized)
                    return
                }
                let request: MacAction
                switch action {
                case .displayControls where !self.interactiveControls:
                    request = self.extendedDetails ? .deviceStatus : .status
                case .scanWiFiProfiles, .scanWiFi:
                    request = WiFiNetworks.scanAction(includeProfiles: action == .scanWiFiProfiles && self.hotspotProfiles,
                                                      instant: self.instantHotspot, known: self.canScanProfiles)
                case .detail where !self.shortcutControls, .toggleWiFi where !self.shortcutControls,
                     .joinAndConfirm where !self.shortcutControls,
                     .joinHotspot where !self.instantHotspot,
                     .openSiri where !self.siriText, .askSiri where !self.siriText,
                     .unlock where !self.interactiveControls, .brightness where !self.interactiveControls,
                     .artworkChanges where !self.interactiveControls:
                    continuation.resume(returning: MacResult(.failed, Self.updateRequired))
                    return
                case .scanKnown where !self.canScanProfiles: request = .scan
                case .networkConfiguration(let ssid) where !self.extendedDetails: request = .networkDetails(ssid: ssid)
                case .deviceStatus where !self.extendedDetails: request = .status
                case .shortcutArtwork where !self.extendedDetails:
                    continuation.resume(returning: MacResult(.failed, Self.updateRequired))
                    return
                default: request = action
                }
                if case .networkDetails = request, !self.canReadNetworkDetails {
                    continuation.resume(returning: MacResult(.failed, Self.updateRequired))
                    return
                }
                guard self.systemAvailable, !action.requiresNativeControls || self.nativeControls else {
                    continuation.resume(returning: MacResult(.failed, Self.updateRequired))
                    return
                }
                guard self.pending == nil else {
                    continuation.resume(returning: MacResult(.failed, "Another action is running."))
                    return
                }
                do {
                    switch request {
                    case .volume: self.previewWindows[.volume] = nil
                    case .brightness: self.previewWindows[.brightness] = nil
                    default: break
                    }
                    let id = try self.allocateID()
                    try self.enqueue(.message(.request(id: id, action: request)), control: true, type: .withResponse)
                    switch request {
                    case .openSiri, .askSiri: self.siriActive = true
                    default: break
                    }
                    let unlocking = request == .unlock
                    if unlocking { UnlockDiagnostics.record("BLE unlock queued") }
                    self.pending = (id, { result in
                        if unlocking { UnlockDiagnostics.record("BLE unlock result=\(result.status.rawValue)") }
                        continuation.resume(returning: result)
                    })
                    let sessionID = self.generation
                    // Only a Mac supporting cancellation can keep a slow provider request open.
                    let timeout: Int
                    if case .askSiri = request, self.siriDismiss { timeout = 45 } else { timeout = 20 }
                    self.queue.asyncAfter(deadline: .now() + .seconds(timeout)) {
                        guard self.generation == sessionID, self.pending?.id == id else { return }
                        if unlocking { UnlockDiagnostics.record("BLE unlock receipt timeout") }
                        self.fail("No result received. Check the Mac before retrying.")
                    }
                    self.pump()
                } catch {
                    continuation.resume(returning: MacResult(.failed, "Invalid request or busy Bluetooth queue."))
                }
            }
        }
    }

    private enum Stage {
        case idle, connecting, services, characteristics, subscribing
        case serverHello, serverFinish, approval, ready, failed
    }

    private enum Payload {
        case handshake(Data, SecureFrameKind)
        case message(SecureMessage)
    }

    private struct Job {
        let token: UUID
        var payload: Payload
        let control: Bool
        let type: CBCharacteristicWriteType
        var frameCount: Int
        var byteCount: Int
    }

    private struct WriteRecord {
        let id: UInt64
        let frames: [Data]
        let characteristic: CBCharacteristic
        let unlocking: Bool
        let type: CBCharacteristicWriteType
        var index = 0
    }

    private let queue = DispatchQueue(label: "remote.client")
    private let log = RemoteLog(category: "client")
    private let deviceName: String
    private let defaults: UserDefaults
    private let trust: PeerTrustStore
    private var manager: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var secureInput: CBCharacteristic?
    private var secureControl: CBCharacteristic?
    private var stage: Stage = .idle
    private var isRunning = false
    private var forgetBlocked = false
    private var skipSavedPeripheral = false
    private var handshake: SecureHandshake?
    private var session: SecureSession?
    private var peerPublicKey: Data?
    private var assembler = SecureFrameAssembler()
    private var generation = UUID()
    private var linkedAt: TimeInterval?
    private var interruptedAt: TimeInterval?
    private var stageTimer = UUID()
    private var receiveTimer = UUID()
    private var receiveStarted: TimeInterval?
    private var nextID: UInt64 = 1
    private var lastReceivedID: UInt64?
    private var jobs: [Job] = []
    private var record: WriteRecord?
    private var writeOutstanding = false
    private var queuedFrames = 0
    private var queuedBytes = 0
    private var pendingX = 0.0
    private var pendingY = 0.0
    private var pendingScrollX = 0.0
    private var pendingScrollY = 0.0
    private var scrollPhase = ScrollPhase.changed

    private static let lastPeripheralKey = "lastPeripheral"
    private static let maximumFrames = 2048
    private static let maximumBytes = 64 * 1024
    private static let updateRequired = "Update MyMac on both devices to use a secure connection."

    #if os(iOS)
    @MainActor
    #endif
    public convenience init(
        deviceName: String = RemoteClient.localDeviceName,
        defaults: UserDefaults = .standard
    ) {
        self.init(deviceName: deviceName, defaults: defaults, keyStore: nil)
    }

    #if os(iOS)
    @MainActor
    #endif
    public init(
        deviceName: String = RemoteClient.localDeviceName,
        defaults: UserDefaults = .standard,
        keyStore: (any SecureKeyStore)?
    ) {
        self.deviceName = deviceName
        self.defaults = defaults
        trust = PeerTrustStore(store: keyStore ?? KeychainSecureKeyStore(
            service: "com.altay.lazyremote.client.security"
        ))
        super.init()
    }

    public func start() {
        queue.async { self.startOnQueue() }
    }

    private func startOnQueue() {
        guard !forgetBlocked else {
            log.error("start refused: previous Forget Mac failed")
            report(.failed("Could not forget this Mac securely. Retry Forget Mac before reconnecting."))
            return
        }
        guard manager == nil else {
            log.info("start ignored: already running")
            return
        }
        log.info("start")
        isRunning = true
        stage = .idle
        manager = CBCentralManager(delegate: self, queue: queue)
    }

    public func stop() {
        queue.async { self.stopOnQueue() }
    }

    private func stopOnQueue() {
        log.info("stop stage=\(stage)")
        interruptedAt = nil
        isRunning = false
        if manager?.state == .poweredOn { manager?.stopScan() }
        let previous = peripheral
        peripheral = nil
        resetConnection()
        if let previous { manager?.cancelPeripheralConnection(previous) }
        manager = nil
        report(.stopped)
    }

    /// Asynchronously stops, forgets only the selected Mac's trust and transport,
    /// and restarts if running. The private identity is retained. Deletion failure
    /// leaves the client stopped and reports `.failed`; retry this method to recover.
    public func forgetMac() {
        queue.async {
            let restart = self.isRunning
            let selected = self.peripheral?.identifier
                ?? self.defaults.string(forKey: Self.lastPeripheralKey).flatMap(UUID.init(uuidString:))
            self.stopOnQueue()
            do {
                DispatchQueue.main.async { self.onSnapshot?(nil) }
                if let selected { try self.automation.forget(selected) }
                if let selected, let peer = try self.trust.peer(for: selected) {
                    try self.trust.forget(peer.id)
                }
                self.defaults.removeObject(forKey: Self.lastPeripheralKey)
                self.forgetBlocked = false
                self.log.info("forgetMac succeeded mac=\(selected.map(RemoteLog.id) ?? "none") restart=\(restart)")
                if restart { self.startOnQueue() }
            } catch {
                self.log.error("forgetMac failed: \(RemoteLog.describe(error))")
                self.forgetBlocked = true
                self.stage = .failed
                self.report(.failed("Could not forget this Mac securely. Retry Forget Mac before reconnecting."))
            }
        }
    }

    /// Drag samples are replaceable until sealed. Never queue a backlog or
    /// let a preview overtake the final acknowledged control write.
    public func preview(_ channel: SliderChannel, percent: Int) {
        queue.async {
            guard self.scope == .phone, self.stage == .ready, !self.parkedPhone,
                  self.systemAvailable, self.levelPreview, (0...100).contains(percent) else { return }
            if self.previewWindows[channel] != nil {
                self.previewWindows[channel]?.latest = percent
            } else {
                self.sendPreview(channel, percent: percent)
            }
        }
    }

    // Send the first change immediately, then at most one sample per frame.
    // Replacing the slot leaves no queued trajectory after a fast reversal.
    private func sendPreview(_ channel: SliderChannel, percent: Int) {
        let token = UUID()
        previewWindows[channel] = (token, nil)
        queue.asyncAfter(deadline: .now() + .milliseconds(16)) { [weak self] in
            guard let self, let window = self.previewWindows[channel], window.id == token else { return }
            self.previewWindows[channel] = nil
            guard let next = window.latest, self.stage == .ready, self.scope == .phone, !self.parkedPhone else { return }
            self.sendPreview(channel, percent: next)
        }
        let payload = Payload.message(.levelPreview(channel, percent: percent))
        if let last = jobs.indices.last,
           case .message(.levelPreview(let kind, _)) = jobs[last].payload, kind == channel {
            jobs[last].payload = payload
        } else if jobs.isEmpty, peripheral?.canSendWriteWithoutResponse == true {
            do {
                try enqueue(payload, control: false, type: .withoutResponse)
                pump()
            } catch { failSecurity(error) }
        }
    }

    public func send(_ event: KeyEvent) {
        queue.async { self.enqueueInput(.key(event)) }
    }

    public func tap(_ command: Command) {
        send(KeyEvent(command: command, isDown: true))
        send(KeyEvent(command: command, isDown: false))
    }

    public func move(dx: Double, dy: Double) {
        queue.async {
            guard self.scope == .phone, self.stage == .ready, dx.isFinite, dy.isFinite else { return }
            self.pendingX = max(-32768, min(32767, self.pendingX + dx))
            self.pendingY = max(-32768, min(32767, self.pendingY + dy))
            self.pump()
        }
    }

    public func click(_ button: MouseButton, count: UInt8) {
        queue.async { self.enqueueInput(.pointer(.click(button: button, count: count))) }
    }

    /// Reliable, and flushes pending moves first, so a drag's last moves land before the release.
    public func press(_ button: MouseButton, isDown: Bool) {
        queue.async { self.enqueueInput(.pointer(.button(button, isDown: isDown))) }
    }

    public func swipe(_ direction: SwipeDirection) {
        queue.async { self.enqueueInput(.pointer(.swipe(direction))) }
    }

    /// `changed` and `momentum` deltas are coalesced and sent like cursor moves. The
    /// other phases are sent reliably, since a lost one leaves an app stuck mid-scroll.
    public func scroll(dx: Double, dy: Double, phase: ScrollPhase) {
        queue.async {
            guard self.scope == .phone, self.stage == .ready, dx.isFinite, dy.isFinite else { return }
            switch phase {
            case .changed, .momentum:
                self.scrollPhase = phase
                self.pendingScrollX = max(-32768, min(32767, self.pendingScrollX + dx))
                self.pendingScrollY = max(-32768, min(32767, self.pendingScrollY + dy))
                self.pump()
            case .began, .ended, .momentumBegan, .momentumEnded:
                let x = max(-32768, min(32767, dx)).rounded(.towardZero)
                let y = max(-32768, min(32767, dy)).rounded(.towardZero)
                // Flushes the deltas still pending under the previous phase first.
                self.enqueueInput(.pointer(.scroll(dx: Int16(x), dy: Int16(y), phase: phase)))
                self.pendingScrollX = 0
                self.pendingScrollY = 0
            }
        }
    }

    /// Live typing: backspaces `delete` characters on the Mac, then types `insert`. Never retried.
    public func sendEdit(delete: Int, insert: String) {
        queue.async {
            guard self.scope == .phone, self.stage == .ready else { return }
            do {
                let (frames, bytes) = try self.cost(.message(.textEdit(delete: delete, insert: insert)), type: .withResponse)
                // Headroom keeps keys and pointer events queueable. A full queue (BLE stalled) drops the
                // edit rather than failing the session; it is never retried, so the Mac text may then differ.
                guard self.queuedFrames + frames <= Self.maximumFrames - 256,
                      self.queuedBytes + bytes <= Self.maximumBytes - 8 * 1024 else {
                    self.log.error("textEdit dropped: write queue full")
                    DispatchQueue.main.async { self.onTextEditDropped?() }
                    return
                }
            } catch { return self.failSecurity(error) }
            self.enqueueInput(.textEdit(delete: delete, insert: insert))
        }
    }

    /// Sets the Mac's Spotlight search field. Only the latest query matters, so a query
    /// still queued is replaced in place (keeping its order among keys).
    public func setSpotlightQuery(_ query: String) {
        queue.async {
            guard self.scope == .phone, self.stage == .ready else { return }
            do {
                let payload = Payload.message(.spotlightQuery(query))
                if let index = self.jobs.firstIndex(where: {
                    if case .message(.spotlightQuery) = $0.payload { return true }
                    return false
                }) {
                    let (frames, bytes) = try self.cost(payload, type: .withResponse)
                    self.queuedFrames += frames - self.jobs[index].frameCount
                    self.queuedBytes += bytes - self.jobs[index].byteCount
                    self.jobs[index].payload = payload
                    self.jobs[index].frameCount = frames
                    self.jobs[index].byteCount = bytes
                } else {
                    self.enqueueInput(.spotlightQuery(query))
                }
            } catch { self.failSecurity(error) }
        }
    }

    /// Interrupt an in-flight answer without competing for the request slot.
    public func dismissSiri() {
        queue.async {
            guard self.siriActive, self.scope == .phone, self.stage == .ready,
                  self.siriText, self.siriDismiss else { return }
            self.siriActive = false
            do {
                try self.enqueue(.message(.dismissSiri), control: true, type: .withResponse)
                self.pump()
            } catch { self.failSecurity(error) }
        }
    }

    public func setSpotlightWatch(_ isOn: Bool) {
        queue.async {
            guard self.scope == .phone, self.stage == .ready else { return }
            do {
                try self.enqueue(.message(.spotlightWatch(isOn)), control: true, type: .withResponse)
                self.watchingSpotlight = isOn
                self.pump()
            } catch { self.failSecurity(error) }
        }
    }

    private func enqueueInput(_ message: SecureMessage) {
        guard scope == .phone, stage == .ready else { return }
        do {
            try captureMove()
            try captureScroll()
            try enqueue(.message(message), control: false, type: .withResponse)
            heldInputs.record(message)
            pump()
        } catch { failSecurity(error) }
    }

    private func captureMove() throws {
        let dx = pendingX.rounded(.towardZero)
        let dy = pendingY.rounded(.towardZero)
        guard dx != 0 || dy != 0 else { return }
        try enqueue(.message(.pointer(.move(dx: Int16(dx), dy: Int16(dy)))),
                    control: false, type: .withoutResponse)
        pendingX -= dx
        pendingY -= dy
    }

    private func captureScroll() throws {
        let dx = pendingScrollX.rounded(.towardZero)
        let dy = pendingScrollY.rounded(.towardZero)
        guard dx != 0 || dy != 0 else { return }
        try enqueue(.message(.pointer(.scroll(dx: Int16(dx), dy: Int16(dy), phase: scrollPhase))),
                    control: false, type: .withoutResponse)
        pendingScrollX -= dx
        pendingScrollY -= dy
    }

    private func allocateID() throws -> UInt64 {
        guard nextID < UInt64.max else { throw SecureError.sequenceExhausted }
        let id = nextID
        nextID += 1
        return id
    }

    private func cost(_ payload: Payload, type: CBCharacteristicWriteType) throws -> (frames: Int, bytes: Int) {
        guard let peripheral else { throw SecureError.wrongPhase }
        let size: Int
        switch payload {
        case .handshake(let data, _): size = data.count
        case .message(let message): size = try message.encoded().count + 28
        }
        let mtu = peripheral.maximumWriteValueLength(for: type)
        guard mtu >= 20 else { throw SecureWireError.malformed }
        let frames = (size + mtu - 17) / (mtu - 16)
        return (frames, size + frames * 16)
    }

    private func enqueue(_ payload: Payload, control: Bool, type: CBCharacteristicWriteType) throws {
        let (frames, bytes) = try cost(payload, type: type)
        guard queuedFrames + frames <= Self.maximumFrames,
              queuedBytes + bytes <= Self.maximumBytes else { throw SecureWireError.oversized }
                let token = UUID()
                jobs.append(Job(token: token, payload: payload, control: control, type: type,
                    frameCount: frames, byteCount: bytes))
        queuedFrames += frames
        queuedBytes += bytes
                let generation = self.generation
                queue.asyncAfter(deadline: .now() + 30) {
            guard self.generation == generation,
                self.jobs.contains(where: { $0.token == token }) else { return }
            self.fail("Secure write queue timed out. Reconnect to the Mac.")
                }
    }

    private func pump() {
        guard let peripheral, peripheral.state == .connected, stage != .failed,
              !writeOutstanding else { return }
        do {
            if record == nil {
                if jobs.isEmpty, stage == .ready, peripheral.canSendWriteWithoutResponse {
                    try captureMove()
                    try captureScroll()
                }
                guard let job = jobs.first else { return }
                if job.type == .withoutResponse, !peripheral.canSendWriteWithoutResponse { return }
                guard let characteristic = job.control ? secureControl : secureInput else {
                    throw SecureError.wrongPhase
                }
                let data: Data
                let kind: SecureFrameKind
                switch job.payload {
                case .handshake(let value, let frameKind):
                    data = value
                    kind = frameKind
                case .message(let message):
                    guard var session else { throw SecureError.wrongPhase }
                    data = try session.seal(message.encoded(), lane: job.control ? .clientControl : .clientInput)
                    self.session = session
                    kind = job.control ? .encryptedControl : .encryptedInput
                }
                let id = try allocateID()
                let frames = try SecureFrame.fragment(data, kind: kind, id: id,
                    mtu: peripheral.maximumWriteValueLength(for: job.type))
                let bytes = frames.reduce(0) { $0 + $1.count }
                let frameBudget = queuedFrames - job.frameCount + frames.count
                let byteBudget = queuedBytes - job.byteCount + bytes
                guard frameBudget <= Self.maximumFrames, byteBudget <= Self.maximumBytes else {
                    throw SecureWireError.oversized
                }
                queuedFrames = frameBudget
                queuedBytes = byteBudget
                jobs.removeFirst()
                let unlocking: Bool
                if case .message(.request(_, .unlock)) = job.payload { unlocking = true }
                else { unlocking = false }
                record = WriteRecord(id: id, frames: frames, characteristic: characteristic,
                                     unlocking: unlocking, type: job.type)
                let generation = self.generation
                queue.asyncAfter(deadline: .now() + 30) {
                    guard self.generation == generation, self.record?.id == id else { return }
                    self.fail("Secure transfer timed out. Reconnect to the Mac.")
                }
            }
            while var current = record {
                if current.type == .withoutResponse, !peripheral.canSendWriteWithoutResponse { return }
                if current.type == .withResponse {
                    writeOutstanding = true
                    if current.unlocking && current.index == 0 { UnlockDiagnostics.record("BLE unlock write started") }
                    peripheral.writeValue(current.frames[current.index], for: current.characteristic, type: .withResponse)
                    return
                }
                peripheral.writeValue(current.frames[current.index], for: current.characteristic, type: .withoutResponse)
                queuedFrames -= 1
                queuedBytes -= current.frames[current.index].count
                current.index += 1
                record = current.index == current.frames.count ? nil : current
            }
            if !jobs.isEmpty || (stage == .ready && hasPendingDeltas) { pump() }
        } catch { failSecurity(error) }
    }

    private func resetConnection() {
        linkedAt = nil
        pending?.callback(.disconnected)
        pending = nil
        ownKey = nil
        parkedPhone = false
        heldInputs = HeldInputs()
        watchingSpotlight = false
        systemAvailable = false
        instantHotspot = false
        hotspotProfiles = false
        nativeControls = false
        canReadNetworkDetails = false
        levelPreview = false
        previewWindows.removeAll()
        siriActive = false
        siriDismiss = false
        siriText = false
        interactiveControls = false
        shortcutControls = false
        extendedDetails = false
        canScanProfiles = false
        DispatchQueue.main.async { self.onPairingCode?(nil) }
        generation = UUID()
        stageTimer = UUID()
        receiveTimer = UUID()
        receiveStarted = nil
        stage = .idle
        secureInput = nil
        secureControl = nil
        handshake = nil
        session = nil
        peerPublicKey = nil
        assembler.reset()
        lastReceivedID = nil
        nextID = 1
        jobs.removeAll()
        record = nil
        writeOutstanding = false
        queuedFrames = 0
        queuedBytes = 0
        pendingX = 0
        pendingY = 0
        pendingScrollX = 0
        pendingScrollY = 0
        scrollPhase = .changed
    }

    private var hasPendingDeltas: Bool {
        [pendingX, pendingY, pendingScrollX, pendingScrollY].contains { abs($0) >= 1 }
    }

    private func armStageTimeout(_ seconds: TimeInterval = 10) {
        let token = UUID()
        stageTimer = token
        let generation = self.generation
        queue.asyncAfter(deadline: .now() + seconds) {
            guard self.generation == generation, self.stageTimer == token,
                  self.stage != .ready, self.stage != .idle, self.stage != .failed else { return }
            self.log.error("stage timeout after \(Int(seconds))s in stage=\(self.stage)")
            self.fail("Secure connection timed out. Reconnect and check approval on the Mac.")
        }
    }

    private func failSecurity(_ error: Error) {
        log.error("security failure in stage=\(stage): \(RemoteLog.describe(error))")
        if error as? SecureError == .identityChanged {
            fail("This Mac's identity changed. Verify the Mac, then use Forget Mac to pair again.")
        } else {
            fail("Secure connection failed. Update both apps and reconnect; verify the Mac before using Forget Mac.")
        }
    }

    private func fail(_ message: String) {
        guard stage != .failed else { return }
        interruptedAt = nil
        log.error("fail in stage=\(stage) mac=\(peripheral.map { RemoteLog.id($0.identifier) } ?? "none"): \(message)")
        resetConnection()
        stage = .failed
        if manager?.state == .poweredOn { manager?.stopScan() }
        report(.failed(message))
        if let peripheral { manager?.cancelPeripheralConnection(peripheral) }
    }

    private func scan() {
        guard isRunning, stage == .idle, let manager, manager.state == .poweredOn else { return }
        let saved = defaults.string(forKey: Self.lastPeripheralKey).flatMap(UUID.init(uuidString:))
        if background {
            guard let saved else { fail("Open MyMac to pair first."); return }
            do {
                #if os(watchOS)
                guard try trust.peer(for: saved) != nil else { throw SecureError.identityChanged }
                #else
                _ = try automation.credential(saved)
                #endif
            } catch { fail("Unlock and connect to your approved Mac first."); return }
        }
        if !skipSavedPeripheral, let saved,
           let known = manager.retrievePeripherals(withIdentifiers: [saved]).first {
            log.info("using saved mac=\(RemoteLog.id(saved))")
            connect(to: known)
            return
        }
        log.info("scanning saved=\(saved.map(RemoteLog.id) ?? "none") skipSaved=\(skipSavedPeripheral)")
        skipSavedPeripheral = false
        report(.scanning)
        manager.scanForPeripherals(withServices: [RemoteService.uuid])
    }

    private func connect(to peripheral: CBPeripheral, systemReconnecting: Bool = false) {
        resetConnection()
        self.peripheral = peripheral
        peripheral.delegate = self
        stage = .connecting
        log.info("connect mac=\(RemoteLog.id(peripheral.identifier)) name=\(Self.describe(peripheral)) state=\(peripheral.state.rawValue)")
        report(.connecting(Self.describe(peripheral)))
        // A system-initiated retry still needs our timeout, fresh service
        // discovery and authentication. Never issue a second connect for it.
        if !systemReconnecting {
            #if os(iOS)
            manager?.connect(peripheral, options: [CBConnectPeripheralOptionEnableAutoReconnect: true])
            #else
            manager?.connect(peripheral)
            #endif
        }
        let generation = self.generation
        let id = peripheral.identifier
        queue.asyncAfter(deadline: .now() + 5) {
            guard self.generation == generation, self.stage == .connecting,
                  let peripheral = self.peripheral, peripheral.identifier == id else { return }
            // Core Bluetooth never times out a pending connect; a Mac whose address rotated is only found by scanning.
            self.log.error("connect timed out after 5s mac=\(RemoteLog.id(id)); falling back to scan")
            self.manager?.cancelPeripheralConnection(peripheral)
            self.peripheral = nil
            self.resetConnection()
            self.skipSavedPeripheral = true
            self.scan()
        }
    }

    #if os(iOS)
    @MainActor
    #endif
    public static var localDeviceName: String {
        #if os(iOS)
        return UIDevice.current.name
        #elseif os(watchOS)
        return "Apple Watch"
        #else
        return Host.current().localizedName ?? "Mac"
        #endif
    }

    private static func describe(_ peripheral: CBPeripheral) -> String {
        peripheral.name ?? RemoteService.defaultName
    }

    private func report(_ status: Status) {
        log.info("status \(status)")
        DispatchQueue.main.async { self.onStatus?(status) }
    }
}

extension RemoteClient: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === manager else { return }
        if central.state != .poweredOn { interruptedAt = nil }
        log.info("central state=\(RemoteLog.describe(central.state)) stage=\(stage)")
        switch central.state {
        case .poweredOn: scan()
        case .poweredOff, .unauthorized, .unsupported:
            let failed = stage == .failed
            peripheral = nil
            resetConnection()
            if failed { stage = .failed }
            switch central.state {
            case .poweredOff: report(.poweredOff)
            case .unauthorized: report(.unauthorized)
            default: report(.unsupported)
            }
        default:
            let failed = stage == .failed
            peripheral = nil
            resetConnection()
            if failed { stage = .failed }
        }
    }

    public func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        guard central === manager, isRunning, stage == .idle else { return }
        // Never redirect a pending automation to another nearby Mac.
        if let selected = defaults.string(forKey: Self.lastPeripheralKey) {
            guard selected == peripheral.identifier.uuidString else { return }
        } else if background { return }
        log.info("discovered mac=\(RemoteLog.id(peripheral.identifier)) name=\(Self.describe(peripheral)) rssi=\(RSSI)")
        central.stopScan()
        connect(to: peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === manager, peripheral === self.peripheral, stage == .connecting else {
            log.info("ignored didConnect mac=\(RemoteLog.id(peripheral.identifier)) stage=\(stage)")
            return
        }
        linkedAt = ProcessInfo.processInfo.systemUptime
        log.info("link connected mac=\(RemoteLog.id(peripheral.identifier)) scope=\(scope) "
            + "writeBytes=\(peripheral.maximumWriteValueLength(for: .withResponse)) "
            + "unacknowledgedBytes=\(peripheral.maximumWriteValueLength(for: .withoutResponse))")
        stage = .services
        armStageTimeout()
        peripheral.discoverServices([RemoteService.uuid])
    }

    public func centralManager(
        _ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?
    ) {
        log.error("link failed mac=\(RemoteLog.id(peripheral.identifier)) stage=\(stage) error=\(RemoteLog.describe(error))")
        guard central === manager, peripheral === self.peripheral, stage == .connecting else { return }
        self.peripheral = nil
        resetConnection()
        scan()
    }

    public func centralManager(
        _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?
    ) {
        disconnected(central, peripheral, systemReconnecting: false, error: error)
    }

    #if os(iOS)
    public func centralManager(
        _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
        timestamp: CFAbsoluteTime, isReconnecting: Bool, error: Error?
    ) {
        disconnected(central, peripheral, systemReconnecting: isReconnecting, error: error)
    }
    #endif

    private func disconnected(
        _ central: CBCentralManager, _ peripheral: CBPeripheral, systemReconnecting: Bool, error: Error?
    ) {
        guard central === manager, peripheral === self.peripheral else { return }
        guard isRunning, stage != .failed else {
            if systemReconnecting { central.cancelPeripheralConnection(peripheral) }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let duration = linkedAt.map { Int((now - $0) * 1000) } ?? 0
        log.error("link disconnected mac=\(RemoteLog.id(peripheral.identifier)) stage=\(stage) durationMs=\(duration) "
            + "background=\(background) parked=\(parkedPhone) pending=\(pending != nil) "
            + "systemRetry=\(systemReconnecting) error=\(RemoteLog.describe(error))")
        if interruptedAt == nil { interruptedAt = now }
        connect(to: peripheral, systemReconnecting: systemReconnecting)
    }
}

extension RemoteClient: CBPeripheralDelegate {
    #if os(iOS)
    public func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        // macOS can withdraw the GATT service while another client keeps the
        // physical link alive. The previous characteristics are no longer valid.
        guard peripheral === self.peripheral, isRunning, stage == .ready,
              invalidatedServices.contains(where: { $0.uuid == RemoteService.uuid }) else { return }
        log.info("service invalidated mac=\(RemoteLog.id(peripheral.identifier)) pending=\(pending != nil)")
        guard defaults.string(forKey: Self.lastPeripheralKey) == peripheral.identifier.uuidString else {
            fail(Self.updateRequired)
            return
        }
        interruptedAt = ProcessInfo.processInfo.systemUptime
        self.peripheral = nil
        resetConnection()
        manager?.cancelPeripheralConnection(peripheral)
        // Wait for fresh advertising instead of reconnecting to a cached
        // peripheral before its service has been published again.
        skipSavedPeripheral = true
        scan()
    }

    public func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard peripheral === self.peripheral, stage == .ready, error == nil, RSSI.intValue != 127 else { return }
        log.info("link sample mac=\(RemoteLog.id(peripheral.identifier)) rssi=\(RSSI)")
    }
    #endif

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral, stage == .services else { return }
        log.info("services found=\(peripheral.services?.map(\.uuid.uuidString) ?? []) error=\(RemoteLog.describe(error))")
        guard error == nil,
              let service = peripheral.services?.first(where: { $0.uuid == RemoteService.uuid }) else {
            fail(Self.updateRequired)
            return
        }
        stage = .characteristics
        armStageTimeout()
        peripheral.discoverCharacteristics([
            RemoteService.secureInputUUID, RemoteService.secureControlUUID, RemoteService.systemV1,
            RemoteService.profileScan, RemoteService.nativeControls, RemoteService.networkDetails,
            RemoteService.extendedDetails, RemoteService.interactiveControls, RemoteService.siriText,
            RemoteService.levelPreview, RemoteService.siriDismiss, RemoteService.instantHotspot,
            RemoteService.hotspotProfiles, RemoteService.shortcutControls
        ], for: service)
    }

    public func peripheral(
        _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?
    ) {
        guard peripheral === self.peripheral, stage == .characteristics,
              service.uuid == RemoteService.uuid else { return }
        secureInput = service.characteristics?.first { $0.uuid == RemoteService.secureInputUUID }
        secureControl = service.characteristics?.first { $0.uuid == RemoteService.secureControlUUID }
        log.info("characteristics input=\(secureInput.map { String($0.properties.rawValue) } ?? "missing") control=\(secureControl.map { String($0.properties.rawValue) } ?? "missing") error=\(RemoteLog.describe(error))")
        guard error == nil, let secureInput, let secureControl,
              secureInput.properties.contains(.write), secureInput.properties.contains(.writeWithoutResponse),
              secureControl.properties.contains(.write), secureControl.properties.contains(.notify) else {
            fail(Self.updateRequired)
            return
        }
        systemAvailable = service.characteristics?.contains { $0.uuid == RemoteService.systemV1 && $0.properties.contains(.read) } == true
        instantHotspot = service.characteristics?.contains {
            $0.uuid == RemoteService.instantHotspot && $0.properties.contains(.read)
        } == true
        hotspotProfiles = service.characteristics?.contains {
            $0.uuid == RemoteService.hotspotProfiles && $0.properties.contains(.read)
        } == true
        nativeControls = service.characteristics?.contains {
            $0.uuid == RemoteService.nativeControls && $0.properties.contains(.read)
        } == true
        levelPreview = service.characteristics?.contains {
            $0.uuid == RemoteService.levelPreview && $0.properties.contains(.read)
        } == true
        siriDismiss = service.characteristics?.contains {
            $0.uuid == RemoteService.siriDismiss && $0.properties.contains(.read)
        } == true
        siriText = service.characteristics?.contains {
            $0.uuid == RemoteService.siriText && $0.properties.contains(.read)
        } == true
        interactiveControls = service.characteristics?.contains {
            $0.uuid == RemoteService.interactiveControls && $0.properties.contains(.read)
        } == true
        shortcutControls = service.characteristics?.contains {
            $0.uuid == RemoteService.shortcutControls && $0.properties.contains(.read)
        } == true
        extendedDetails = service.characteristics?.contains {
            $0.uuid == RemoteService.extendedDetails && $0.properties.contains(.read)
        } == true
        canReadNetworkDetails = service.characteristics?.contains {
            $0.uuid == RemoteService.networkDetails && $0.properties.contains(.read)
        } == true
        canScanProfiles = service.characteristics?.contains {
            $0.uuid == RemoteService.profileScan && $0.properties.contains(.read)
        } == true
        guard systemAvailable || (!background && scope == .phone) else { fail(Self.updateRequired); return }
        stage = .subscribing
        report(.securing(Self.describe(peripheral)))
        armStageTimeout()
        peripheral.setNotifyValue(true, for: secureControl)
    }

    public func peripheral(
        _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?
    ) {
        guard peripheral === self.peripheral, characteristic === secureControl, stage != .failed else { return }
        log.info("notify state notifying=\(characteristic.isNotifying) stage=\(stage) error=\(RemoteLog.describe(error))")
        guard error == nil, characteristic.isNotifying else {
            fail("Secure notifications failed. Reconnect to the Mac.")
            return
        }
        guard stage == .subscribing else { return }
        do {
            let handshake: SecureHandshake
            if scope == .automation {
                let credential = try automation.credential(peripheral.identifier)
                handshake = SecureHandshake(identity: credential.identity, role: .client,
                                            pinnedPeer: credential.pin, automation: true)
            } else {
                let identity = try trust.identity()
                ownKey = identity.publicKey.rawRepresentation
                let pin = try trust.peer(for: peripheral.identifier)?.publicKey
                if background && pin == nil { throw SecureError.identityChanged }
                handshake = SecureHandshake(identity: identity, role: .client, pinnedPeer: pin)
            }
            self.handshake = handshake
            stage = .serverHello
            armStageTimeout()
            try enqueue(.handshake(handshake.start(), .clientHello), control: true, type: .withResponse)
            pump()
        } catch { failSecurity(error) }
    }

    public func peripheral(
        _ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?
    ) {
        guard peripheral === self.peripheral, characteristic === secureControl,
              [.serverHello, .serverFinish, .approval, .ready].contains(stage) else { return }
        guard error == nil, let value = characteristic.value else {
            log.error("notification error stage=\(stage) error=\(RemoteLog.describe(error))")
            fail("Secure notification failed. Reconnect to the Mac.")
            return
        }
        do {
            let now = ProcessInfo.processInfo.systemUptime
            if receiveStarted == nil { receiveStarted = now }
            let complete = try assembler.accept(value, now: now)
            receiveTimer = UUID()
            if let complete {
                receiveStarted = nil
                if let lastReceivedID, complete.id <= lastReceivedID { throw SecureError.replay }
                lastReceivedID = complete.id
                try receive(complete.kind, data: complete.data, from: peripheral)
            } else {
                let token = receiveTimer
                let generation = self.generation
                let remaining = min(10, max(0, 30 - (now - (receiveStarted ?? now))))
                queue.asyncAfter(deadline: .now() + remaining) {
                    guard self.generation == generation, self.receiveTimer == token else { return }
                    self.log.error("incomplete notification message timed out")
                    self.fail("Secure notification transfer timed out. Reconnect to the Mac.")
                }
                if stage == .serverHello || stage == .serverFinish { armStageTimeout() }
            }
        } catch { failSecurity(error) }
    }

    private func receive(_ kind: SecureFrameKind, data: Data, from peripheral: CBPeripheral) throws {
        if stage == .serverHello {
            guard kind == .serverHello, let handshake else { throw SecureError.wrongPhase }
            let finish = try handshake.receiveServerHello(data)
            log.info("serverHello verified; sending clientFinish")
            peerPublicKey = handshake.peerPublicKey
            stage = .serverFinish
            armStageTimeout()
            try enqueue(.handshake(finish, .clientFinish), control: true, type: .withResponse)
            pump()
            return
        }
        guard kind == .encryptedControl else { throw SecureError.wrongPhase }
        if stage == .serverFinish {
            guard let handshake else { throw SecureError.wrongPhase }
            try handshake.receiveServerFinish(data)
            session = try handshake.takeSession()
            log.info("serverFinish verified; session ready, sending device name")
            self.handshake = nil
            stage = .approval
            armStageTimeout(300)
            let intro: SecureMessage
            if systemAvailable {
                guard let peerPublicKey else { throw SecureError.wrongPhase }
                var key: Data?
                if scope == .phone, let ownKey {
                    key = try automation.enroll(peripheral.identifier, mac: peerPublicKey, owner: ownKey)
                }
                if let ownKey {
                    let code = pairingCode(client: ownKey, server: peerPublicKey)
                    DispatchQueue.main.async { self.onPairingCode?(code) }
                }
                intro = .identify(ControlIdentity(name: deviceName, scope: scope, automationKey: key))
            } else {
                intro = .name(deviceName)
            }
            try enqueue(.message(intro), control: true, type: .withResponse)
            pump()
            return
        }
        guard var session else { throw SecureError.wrongPhase }
        let message = try SecureMessage(wire: session.open(data, lane: .serverControl))
        self.session = session
        switch message {
        case .pending, .approved, .revoked: log.info("control message \(message) stage=\(stage)")
        default: break
        }
        switch message {
        case .pending:
            guard stage == .approval else { throw SecureError.wrongPhase }
            armStageTimeout(300)
            report(.awaitingApproval(Self.describe(peripheral)))
        case .approved:
            if parkedPhone { return }
            guard stage == .approval || stage == .ready, let peerPublicKey else { throw SecureError.wrongPhase }
            if scope != .automation {
                let approved = try trust.approve(publicKey: peerPublicKey, name: Self.describe(peripheral), transportID: peripheral.identifier)
                if scope == .phone && systemAvailable {
                    try automation.activate(peripheral.identifier, mac: peerPublicKey)
                }
                if !systemAvailable || defaults.string(forKey: Self.lastPeripheralKey) != peripheral.identifier.uuidString {
                    DispatchQueue.main.async { self.onSnapshot?(nil) }
                }
                defaults.set(peripheral.identifier.uuidString, forKey: Self.lastPeripheralKey)
                if scope == .phone { DispatchQueue.main.async { self.onApprovedMac?(approved.id) } }
            }
            if stage == .approval {
                if let interruptedAt {
                    let elapsed = ProcessInfo.processInfo.systemUptime - interruptedAt
                    log.info("session restored mac=\(RemoteLog.id(peripheral.identifier)) recoveryMs=\(Int(elapsed * 1000))")
                    self.interruptedAt = nil
                }
                #if os(iOS)
                if !background { peripheral.readRSSI() }
                #endif
            }
            stage = .ready
            stageTimer = UUID()
            report(.connected(Self.describe(peripheral)))
            pump()
        case .snapshot(let state):
            guard stage == .ready, systemAvailable else { throw SecureError.wrongPhase }
            DispatchQueue.main.async { self.onSnapshot?(state) }
        case .result(let id, let value):
            guard stage == .ready, systemAvailable, let outstanding = pending,
                  outstanding.id == id else { throw SecureError.wrongPhase }
            pending = nil
            outstanding.callback(value)
        case .revoked:
            DispatchQueue.main.async { self.onSnapshot?(nil) }
            fail("Access was revoked on the Mac. Use Reconnect, then ask its owner to select Allow to pair again.")
        case .spotlightResults(let typed, let titles):
            if parkedPhone { return }
            guard scope == .phone, stage == .ready else { throw SecureError.wrongPhase }
            let results = SpotlightResults(typed: typed, titles: titles)
            DispatchQueue.main.async { self.onSpotlightResults?(results) }
        default: throw SecureError.malformedMessage
        }
    }

    public func peripheral(
        _ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?
    ) {
        guard peripheral === self.peripheral, stage != .failed,
              writeOutstanding, var current = record,
              current.type == .withResponse, characteristic === current.characteristic else { return }
        writeOutstanding = false
        if current.unlocking {
            if error != nil { UnlockDiagnostics.record("BLE unlock write failed") }
            else if current.index + 1 == current.frames.count { UnlockDiagnostics.record("BLE unlock write acknowledged") }
        }
        guard error == nil else {
            log.error("write failed control=\(characteristic === secureControl) stage=\(stage) error=\(RemoteLog.describe(error))")
            fail("Secure write failed. Reconnect to the Mac.")
            return
        }
        queuedFrames -= 1
        queuedBytes -= current.frames[current.index].count
        current.index += 1
        record = current.index == current.frames.count ? nil : current
        if stage == .serverHello || stage == .serverFinish { armStageTimeout() }
        pump()
    }

    public func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        pump()
    }
}
