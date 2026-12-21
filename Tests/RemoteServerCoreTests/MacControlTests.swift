import Foundation
import CoreGraphics
import RemoteProtocol
import RemoteSecurity
import XCTest
@testable import RemoteServerCore

final class MacControlTests: XCTestCase, @unchecked Sendable {
    private final class Storage: SecureKeyStore {
        var values: [String: Data] = [:]
        var failWrites = false
        var failReads = false
        func load(_ account: String) throws -> Data? {
            if failReads { throw SecureError.keychain(-1) }
            return values[account]
        }
        func save(_ data: Data, account: String) throws {
            if failWrites { throw SecureError.keychain(-1) }
            values[account] = data
        }
        func delete(_ account: String) throws { values.removeValue(forKey: account) }
    }

    func testRetiredPresetsAreInert() async {
        let storage = Storage()
        storage.values["networks"] = Data("legacy".utf8)
        let control = MacControl(vault: storage)
        let preset = NetworkPreset(name: "home", ssid: "Home")
        for action: MacAction in [.save(preset: preset, password: "test-secret", create: true), .presets,
                                  .delete(id: preset.id, revision: preset.revision), .connect(id: preset.id)] {
            let result = await control.local(action)
            XCTAssertEqual(result.status, .failed)
            XCTAssertNil(result.presets)
            XCTAssertFalse(result.json.contains("test-secret"))
        }
        XCTAssertEqual(storage.values["networks"], Data("legacy".utf8))
    }

    func testOnlyTheAssociatedWiFiServiceSuppliesDetails() {
        let state: [String: [String: Any]] = [
            "State:/Network/Service/a/IPv4": ["InterfaceName": "en0", "Addresses": ["192.0.2.2"], "Router": "192.0.2.1"],
            "State:/Network/Service/a/DNS": ["ServerAddresses": ["192.0.2.3"]],
            "State:/Network/Service/b/IPv4": ["InterfaceName": "en1", "Addresses": ["192.0.2.4"]],
            "State:/Network/Service/b/DNS": ["ServerAddresses": ["192.0.2.5"]]
        ]
        var info = NetworkDetails(ssid: "Home", connected: true)
        MacHardware.addAddresses(to: &info, device: "en0", state: state)
        XCTAssertEqual(info.address, "192.0.2.2")
        XCTAssertEqual(info.router, "192.0.2.1")
        XCTAssertEqual(info.dns, ["192.0.2.3"])
        var other = NetworkDetails(ssid: "Guest", connected: false)
        MacHardware.addAddresses(to: &other, device: "en0", state: state)
        XCTAssertNil(other.address)
        XCTAssertNil(other.dns)
    }

    func testExtendedDetailsUseOneServiceAndRespectManualDNS() {
        let state: [String: [String: Any]] = [
            "State:/Network/Service/w/IPv4": ["InterfaceName": "en0", "Addresses": ["192.0.2.2"]],
            "State:/Network/Service/w/IPv6": ["InterfaceName": "en0", "Addresses": ["2001:db8::2"], "Router": "fe80::1"],
            "State:/Network/Service/w/DNS": ["ServerAddresses": ["192.0.2.3"]],
            "Setup:/Network/Service/w/IPv4": ["ConfigMethod": "DHCP"],
            "Setup:/Network/Service/w/DNS": ["ServerAddresses": ["192.0.2.8"]],
            "Setup:/Network/Service/w/Proxies": ["ProxyAutoConfigEnable": 1, "ProxyAutoConfigURLString": "secret"],
            "State:/Network/Service/b/IPv6": ["InterfaceName": "en1", "Addresses": ["2001:db8::3"]]
        ]
        var info = NetworkDetails(ssid: "Home", connected: true)
        MacHardware.addAddresses(to: &info, device: "en0", state: state, extended: true)
        XCTAssertEqual(info.ipv4Mode, "Automatic")
        XCTAssertEqual(info.ipv6, ["2001:db8::2"])
        XCTAssertEqual(info.ipv6Router, "fe80::1")
        XCTAssertEqual(info.dns, ["192.0.2.8"])
        XCTAssertEqual(info.dnsManual, true)
        XCTAssertEqual(info.proxyMode, "Automatic")
        var v6 = NetworkDetails(ssid: "IPv6", connected: true)
        MacHardware.addAddresses(to: &v6, device: "en1", state: state, extended: true)
        XCTAssertEqual(v6.ipv6, ["2001:db8::3"])
        XCTAssertNil(v6.address)
        XCTAssertNil(v6.dns)
        XCTAssertNil(v6.proxyMode)
        var old = NetworkDetails(ssid: "Home", connected: true)
        MacHardware.addAddresses(to: &old, device: "en0", state: state)
        XCTAssertNil(old.ipv6)
        XCTAssertNil(old.dnsManual)
        XCTAssertEqual(old.dns, ["192.0.2.3"])
    }

    func testUnlockRequiresLockedLocalConsoleAndMatchingUser() {
        let console = kCGSessionOnConsoleKey as String
        let uid = kCGSessionUserIDKey as String
        let locked = "CGSSessionScreenIsLocked"
        var state: [String: Any] = [console: true, uid: UInt32(501), locked: true]
        XCTAssertFalse(MacControl.isLockedConsole(nil, user: 501))
        XCTAssertTrue(MacControl.isLockedConsole(state, user: 501))
        XCTAssertFalse(MacControl.isLockedConsole(state, user: 502))
        state[console] = false
        XCTAssertFalse(MacControl.isLockedConsole(state, user: 501))
        state[console] = true
        state[locked] = false
        XCTAssertFalse(MacControl.isLockedConsole(state, user: 501))
        state[locked] = nil
        XCTAssertFalse(MacControl.isLockedConsole(state, user: 501))
    }

    func testScreenLockDoesNotInferFromDisplayPower() async {
        XCTAssertNil(MacHardware.isLocked(nil))
        XCTAssertNil(MacHardware.isLocked([:]))
        XCTAssertEqual(MacHardware.isLocked(["CGSSessionScreenIsLocked": true]), true)
        XCTAssertEqual(MacHardware.isLocked(["kCGSSessionOnConsoleKey": true, "kCGSessionLoginDoneKey": true]), false)
        let control = MacControl(vault: Storage())
        let status = await control.local(.deviceStatus)
        XCTAssertNotNil(status.screen)
        XCTAssertNotNil(status.snapshot)
        let legacy = await control.local(.status)
        XCTAssertNil(legacy.screen)
    }

    func testArtworkExcludesUnknownIDsAndRequiresAnOwner() async {
        let control = MacControl(vault: Storage(), shortcuts: { [] })
        let action = MacAction.shortcutArtwork(ids: [UUID()])
        let invalid = await control.local(action)
        XCTAssertEqual(invalid.status, .denied)
        let unknown = await run(control, action, device: UUID())
        XCTAssertEqual(unknown.artwork, [])
    }

    func testShortcutMaskRemovesOpaqueBackground() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 120, height: 120, bitsPerComponent: 8,
            bytesPerRow: 480, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 120, height: 120))
        XCTAssertNil(ShortcutIcons.glyphMask(try XCTUnwrap(context.makeImage())))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 50, y: 30, width: 20, height: 60))
        let mask = try XCTUnwrap(ShortcutIcons.glyphMask(try XCTUnwrap(context.makeImage())))
        let icon = try XCTUnwrap(ShortcutArtwork(id: UUID(), rgb: 0, mask: mask))
        XCTAssertEqual(icon.alpha[20 * 40 + 20], 255)
        XCTAssertEqual(icon.alpha[20 * 40 + 4], 0)
    }

    func testIncrementalArtworkReturnsOnlyChangedEntries() async throws {
        let mask = Data(repeating: 113, count: 400)
        let first = try XCTUnwrap(ShortcutArtwork(id: UUID(), rgb: 0x562233, mask: mask))
        let second = try XCTUnwrap(ShortcutArtwork(id: UUID(), rgb: 0x123456, mask: mask))
        let items = [first, second]
        let control = MacControl(vault: Storage(), shortcuts: {
            items.map { ActionReference(id: $0.id, name: "test") }
        }, readArtwork: { ids in items.filter { ids.contains($0.id) } })
        let result = await run(control, .artworkChanges(ids: [first.id, second.id],
            known: [first.fingerprint, first.fingerprint]), device: UUID())
        XCTAssertEqual(result.artwork, [second])
        let same = await run(control, .artworkChanges(ids: [second.id], known: [second.fingerprint]), device: UUID())
        XCTAssertEqual(same.artwork, [])
    }

    func testSiriDisappearingAfterSubmissionPreservesBriefReplies() {
        var state = SiriController.Response()
        let now = ContinuousClock.now
        XCTAssertEqual(state.panelClosed().status, .sent)
        XCTAssertNil(state.panelClosed().output)
        XCTAssertNil(state.observe("42", now: now))
        XCTAssertNil(state.observe(nil, now: now + .milliseconds(200)))
        XCTAssertEqual(state.panelClosed().output, "42")
        XCTAssertEqual(state.panelClosed().status, .completed)
    }

    func testSiriWaitsPastProviderProgressAndStreamingText() {
        let progress = "正在通过千问处理…"
        func answer(_ lines: [String]) -> String? {
            SiriController.newAnswer(in: [.init(id: "one", lines: lines)], previous: [], prompt: "Question")
        }
        var state = SiriController.Response()
        let start = ContinuousClock.now
        XCTAssertNil(answer([progress]))
        XCTAssertNil(answer(["Question", "正在通过 千问 处理"]))
        XCTAssertNil(state.observe(answer([progress]), now: start + .seconds(8)))
        XCTAssertNil(state.observe(answer([progress, "Part"]), now: start + .seconds(12)))
        XCTAssertNil(state.observe(answer(["Complete"]), now: start + .seconds(13)))
        XCTAssertEqual(state.observe(answer(["Complete"]), now: start + .seconds(15)), "Complete")
        XCTAssertEqual(answer(["正在通过千问处理是什么意思？"]), "正在通过千问处理是什么意思？")
    }

    func testSiriIgnoresPromptAndPreviousReplyEvenWhenCardIsReused() {
        let previous = [SiriController.Card(id: "one", lines: ["17 + 25 =", "42"])]
        XCTAssertNil(SiriController.newAnswer(in: previous, previous: previous, prompt: "Next"))
        let updated = [SiriController.Card(id: "one", lines: ["42", "Next", "189"])]
        XCTAssertEqual(SiriController.newAnswer(in: updated, previous: previous, prompt: "Next"), "189")
        let added = previous + [SiriController.Card(id: "two", lines: ["Next", "42"])]
        XCTAssertEqual(SiriController.newAnswer(in: added, previous: previous, prompt: "Next"), "42")
    }

    func testSiriRequiresLiveRemoteOwnerAndBoundsOutput() async {
        let control = MacControl(vault: Storage())
        let local = await control.local(.openSiri)
        XCTAssertEqual(local, .unauthorized)
        let cancelled = await run(control, .askSiri(text: "Test"), device: UUID(), allowed: false)
        XCTAssertEqual(cancelled, .unauthorized)
        let short = SiriController.reply("17 + 25 =\n42")
        XCTAssertEqual(short.output, "17 + 25 =\n42")
        XCTAssertNil(short.truncated)
        let text = String(repeating: "天气☀️\n", count: 1700)
        let long = SiriController.reply(text)
        XCTAssertEqual(long.truncated, true)
        XCTAssertLessThanOrEqual(long.json.utf8.count, 3000)
        XCTAssertFalse(long.output?.isEmpty ?? true)
        XCTAssertTrue(text.hasPrefix(long.output ?? ""))
    }

    func testUnlockSettingAppliesToEveryPairedDeviceAndRequiresLiveSession() async throws {
        let storage = Storage()
        let control = MacControl(vault: storage)
        let phone = UUID()
        let other = UUID()
        storage.values["screen-unlock.local"] = Data("fixture".utf8)
        let disabled = await run(control, .unlock, device: phone)
        XCTAssertEqual(disabled, .unauthorized)
        let orphan = await run(control, .displayControls, device: other)
        XCTAssertEqual(orphan.canUnlock, false)

        for marker in [phone.uuidString, "paired-devices-v1"] {
            storage.values["screen-unlock.owner"] = Data(marker.utf8)
            for device in [phone, other] {
                let status = await run(control, .displayControls, device: device)
                XCTAssertEqual(status.canUnlock, true)
                XCTAssertFalse(status.json.contains("fixture"))
                XCTAssertFalse(status.json.contains(phone.uuidString))
                let cancelled = await run(control, .unlock, device: device, allowed: false)
                XCTAssertEqual(cancelled, .unauthorized)
            }
            let local = await control.local(.unlock)
            XCTAssertEqual(local, .unauthorized)
        }
        try await control.configureUnlock(password: nil)
        XCTAssertTrue(storage.values.isEmpty)
        let revoked = await run(control, .displayControls, device: other)
        XCTAssertEqual(revoked.canUnlock, false)
    }

    func testInvalidOrUnreadableUnlockSettingDoesNotGrantAccess() async throws {
        let storage = Storage()
        let control = MacControl(vault: storage)
        storage.values["screen-unlock.owner"] = Data("invalid".utf8)
        for failReads in [false, true] {
            storage.failReads = failReads
            let status = await run(control, .displayControls, device: UUID())
            XCTAssertNil(status.canUnlock)
            XCTAssertNotNil(status.screen)
            XCTAssertEqual(status.reason, failReads ? "Keychain access failed. Check the Mac."
                : "Set up Remote Unlock again in MyMac on your Mac.")
            let result = await run(control, .unlock, device: UUID())
            XCTAssertEqual(result.status, .failed)
        }
        XCTAssertEqual(storage.values["screen-unlock.owner"], Data("invalid".utf8))
    }

    private final class FakeDevice: NSObject {
        @objc let deviceName: String
        init(_ name: String) { deviceName = name }
    }

    private final class FakeSession: NSObject {
        @objc weak var delegate: NSObject?
        var devices: [FakeDevice] = []
        var selected: [NSObject] = []
        @objc func startBrowsing() {
            _ = delegate?.perform(NSSelectorFromString("session:updatedFoundDevices:"),
                                  with: self, with: devices as NSArray)
        }
        @objc func stopBrowsing() {}
        @objc(enableRemoteHotspotForDevice:withCompletionHandler:)
        func enable(_ device: NSObject, completion: @escaping (NSObject?, NSError?) -> Void) {
            selected.append(device)
            completion(nil, NSError(domain: "test", code: 1))
        }
    }

    func testDiscoveryIsPassiveAndActivationIsUniqueAndNotRetried() {
        let session = FakeSession()
        session.devices = [FakeDevice("Phone"), FakeDevice("Tablet"), FakeDevice("Tablet")]
        let browser = InstantHotspot(session: session)
        defer { browser.stop() }
        XCTAssertEqual(browser.names(), ["Phone", "Tablet"])
        XCTAssertNil(browser.activate("Tablet", allowed: { true }))
        XCTAssertNil(browser.activate("Phone", allowed: { false }))
        XCTAssertTrue(session.selected.isEmpty)
        XCTAssertNil(browser.activate("Phone", allowed: { true }))
        XCTAssertEqual(session.selected, [session.devices[0]])
    }

    func testHotspotsCannotBeAccessedFromLocalOrBackgroundRequests() async {
        let control = MacControl(vault: Storage())
        let scan = await control.local(.scanWiFi)
        let profiles = await control.local(.scanWiFiProfiles)
        XCTAssertEqual(profiles, .unauthorized)
        let join = await control.local(.joinHotspot(name: "Test"))
        XCTAssertEqual(scan, .unauthorized)
        XCTAssertEqual(join, .unauthorized)
    }

    func testConcurrentJoinIsRejectedBeforeItCanQueueOnAnotherController() async {
        let first = MacControl(vault: Storage())
        let second = MacControl(vault: Storage())
        let release = DispatchSemaphore(value: 0)
        let entered = expectation(description: "First request entered its authorization check")
        let finished = expectation(description: "First request released its reservation")
        // Neither request is authorized to touch the radio, even if the gate regresses.
        first.execute(.joinKnown(ssid: "First"), owner: nil, allowed: {
            entered.fulfill()
            _ = release.wait(timeout: .now() + 3)
            return false
        }) { result in
            XCTAssertEqual(result, .unauthorized)
            finished.fulfill()
        }
        await fulfillment(of: [entered], timeout: 2)
        let result: MacResult = await withCheckedContinuation { continuation in
            second.execute(.joinAutomatic(ssid: "Second"), owner: nil, allowed: { false }) {
                continuation.resume(returning: $0)
            }
        }
        release.signal()
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertEqual(result, MacResult(.failed, "Another action is running."))
        let after = await second.local(.joinHotspot(name: "No local activation"))
        XCTAssertEqual(after, .unauthorized)
    }

    func testPositiveVolumeClearsKeyboardMuteOnlyWhenNeeded() {
        var writes = 0
        func adjust(_ target: Int, muted: Bool?, writable: Bool = true) -> Bool {
            MacHardware.unmuteIfNeeded(percent: target, muted: { muted }) {
                writes += 1
                return writable
            }
        }
        XCTAssertTrue(adjust(0, muted: true))
        XCTAssertTrue(adjust(60, muted: false))
        XCTAssertFalse(adjust(60, muted: nil))
        XCTAssertEqual(writes, 0)
        XCTAssertTrue(adjust(1, muted: true))
        XCTAssertEqual(writes, 1)
        XCTAssertFalse(adjust(100, muted: true, writable: false))
        XCTAssertEqual(writes, 2)
    }

    func testWiFiToggleUsesLivePowerAndVerifiesReadback() {
        var state = MacSnapshot()
        state.wifi = true
        var writes: [Bool] = []
        func change(_ target: Bool?) -> MacResult {
            MacHardware.changeWiFi(target, current: state.wifi == true, setPower: {
                state.wifi = $0
                writes.append($0)
            }, snapshot: { state })
        }
        XCTAssertEqual(change(nil).snapshot?.wifi, false)
        XCTAssertEqual(change(false).snapshot?.wifi, false)
        XCTAssertEqual(change(nil).snapshot?.wifi, true)
        XCTAssertEqual(writes, [false, true])
        let failed = MacHardware.changeWiFi(nil, current: true, setPower: { _ in }, snapshot: { state })
        XCTAssertEqual(failed.status, .unknown)
    }

    func testJoinReceiptWaitsForTargetAndRejectsStaleOrMissingAssociation() {
        let target = Data("Forget".utf8)
        var state = MacSnapshot()
        state.wifi = true
        var waits = 0
        let result = MacHardware.confirmJoin(target: target, allowed: { true },
            associated: { state.ssid == "Forget" }, snapshot: { state }) {
                waits += 1
                state.ssid = waits == 1 ? "Old" : "Forget"
            }
        XCTAssertEqual(waits, 12) // Two polls to find the target, then ten stable intervals.
        XCTAssertEqual(result, MacResult(snapshot: state))
        let lost = MacHardware.confirmJoin(target: target, allowed: { true },
            associated: { false }, snapshot: { XCTFail("No association"); return state }, wait: {})
        XCTAssertEqual(lost.status, .unknown)
        XCTAssertNil(lost.snapshot)
        let revoked = MacHardware.confirmJoin(target: target, allowed: { false },
            associated: { true }, snapshot: { state }, wait: { XCTFail("Stop after revocation") })
        XCTAssertEqual(revoked.status, .unknown)
    }

    func testJoinReceiptComparesSSIDBytesAndRechecksAssociation() {
        var state = MacSnapshot()
        state.ssid = "Café"
        state.wifi = true
        let wrongBytes = MacHardware.confirmJoin(target: Data("Cafe\u{301}".utf8), allowed: { true },
            associated: { true }, snapshot: { state }, wait: {})
        XCTAssertEqual(wrongBytes.status, .unknown)
        var connected = true
        let changed = MacHardware.confirmJoin(target: Data("Café".utf8), allowed: { true },
            associated: { connected }, snapshot: { connected = false; return state }, wait: {})
        XCTAssertEqual(changed.status, .unknown)
    }

    func testMacDetailOnlyReturnsRequestedValue() async throws {
        let control = MacControl(vault: Storage())
        for field in MacDetail.allCases {
            let result = await control.local(.detail(field: field))
            XCTAssertNil(result.snapshot)
            XCTAssertNil(result.screen)
            XCTAssertNil(result.canUnlock)
            if [.model, .systemVersion, .build, .appearance].contains(field) {
                XCTAssertEqual(result.status, .completed)
            }
            if result.status == .completed {
                XCTAssertFalse(try XCTUnwrap(result.output).isEmpty)
            } else {
                XCTAssertEqual(result.status, .failed)
                XCTAssertNil(result.output)
            }
        }
    }

    func testAutomaticWiFiUsesSystemCredentialsAndRejectsDowngrade() {
        typealias Plan = MacHardware.JoinPlan
        XCTAssertEqual(Plan.select(.automatic, secured: true, known: true, savedProtected: true, mixed: false), .system)
        XCTAssertEqual(Plan.select(.automatic, secured: false, known: false, savedProtected: false, mixed: false), .open)
        XCTAssertEqual(Plan.select(.automatic, secured: true, known: false, savedProtected: false, mixed: false), .ask)
        XCTAssertEqual(Plan.select(.known, secured: false, known: false, savedProtected: false, mixed: false), .unavailable)
        XCTAssertEqual(Plan.select(.known, secured: true, known: true, savedProtected: true, mixed: true), .mismatch)
        XCTAssertEqual(Plan.select(.automatic, secured: false, known: false, savedProtected: true, mixed: false), .mismatch)
        XCTAssertEqual(Plan.select(.protected, secured: false, known: false, savedProtected: false, mixed: false), .mismatch)
        XCTAssertEqual(Plan.select(.open, secured: true, known: true, savedProtected: true, mixed: false), .mismatch)
        XCTAssertEqual(Plan.select(.password("new"), secured: true, known: true, savedProtected: true, mixed: false), .password("new"))
    }

    func testEveryShortcutIsAvailableWithoutRegistrationAcrossPagesAndDevices() async throws {
        let list = (0..<90).map { ActionReference(id: UUID(), name: "自动化 \($0)") }
        let control = MacControl(vault: Storage(), shortcuts: { list }, launch: { item, input in
            XCTAssertEqual(item.kind, .shortcut)
            XCTAssertEqual(item.target, list[89].id.uuidString)
            XCTAssertEqual(input, "value")
            return MacResult(.completed, "Ran shortcut")
        })
        for device in [UUID(), UUID()] {
            var page = await run(control, .actions, device: device)
            XCTAssertEqual(page.truncated, true)
            var seen = Set<UUID>()
            while true {
                XCTAssertLessThanOrEqual(page.json.utf8.count, 3000)
                for item in try XCTUnwrap(page.actions) { XCTAssertTrue(seen.insert(item.id).inserted) }
                guard page.truncated == true else { break }
                let cursor = try XCTUnwrap(page.actions?.last?.id)
                page = await run(control, .actionPage(after: cursor), device: device)
            }
            XCTAssertEqual(seen, Set(list.map(\.id)))
            let action = MacAction.run(id: list[89].id, input: "value")
            let result = await run(control, action, device: device)
            XCTAssertEqual(result.reason, "Ran shortcut")
            let expired = await run(control, action, device: device, allowed: false)
            XCTAssertEqual(expired.status, .denied)
            let invalid = await run(control, .run(id: UUID(), input: nil), device: device)
            XCTAssertEqual(invalid.status, .denied)
        }
    }

    private func run(_ control: MacControl, _ action: MacAction, device: UUID, allowed: Bool = true) async -> MacResult {
        await withCheckedContinuation { continuation in
            control.execute(action, owner: device, allowed: { allowed }) { continuation.resume(returning: $0) }
        }
    }

    func testPerDeviceAuthorizationStdinOutputAndScriptReplacement() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("cat".utf8).write(to: url)
        let control = MacControl(vault: Storage(), shortcuts: { [] })
        let device = UUID()
        let operation = try LocalOperation(name: "Echo", device: device, kind: .shell, target: url.path,
                                           defaultInput: "default", acceptsInput: true, returnsOutput: true)
        try await control.configure(operation)
        let actions = await run(control, .actions, device: device)
        XCTAssertEqual(actions.actions?.first?.id, operation.id)
        XCTAssertFalse(actions.json.contains(url.path))
        let input = #"{"value":"中文 $HOME ' ; |"}"#
        let request = MacAction.run(id: operation.id, input: input)
        let response = await run(control, request, device: device)
        XCTAssertEqual(response.status, .completed)
        XCTAssertEqual(response.output, input)
        let preset = await run(control, .run(id: operation.id, input: nil), device: device)
        XCTAssertEqual(preset.output, "default")
        let other = await run(control, request, device: UUID())
        XCTAssertEqual(other.status, .denied)
        let expired = await run(control, request, device: device, allowed: false)
        XCTAssertEqual(expired.status, .denied)
        try Data("echo changed".utf8).write(to: url)
        let changed = await run(control, request, device: device)
        XCTAssertEqual(changed.status, .denied)
        try await control.configure(operation, remove: true)
        let removed = await run(control, request, device: device)
        XCTAssertEqual(removed.status, .denied)
    }

    func testInvalidAccessAndMissingOperationDoNotRun() async throws {
        let control = MacControl(vault: Storage(), shortcuts: { [] })
        let result = await control.local(.run(id: UUID(), input: nil))
        XCTAssertEqual(result.status, .denied)
        let invalid = await control.local(.volume(percent: 101))
        XCTAssertEqual(invalid.status, .failed)
        XCTAssertThrowsError(try LocalOperation(name: "Not a shortcut", device: UUID(), kind: .shortcut,
                                               target: "Not a UUID", defaultInput: nil,
                                               acceptsInput: false, returnsOutput: false))
    }

    func testReadOnlyMacStatus() async throws {
        let result = await MacControl(vault: Storage()).local(.status)
        let status = try XCTUnwrap(result.snapshot)
        XCTAssertEqual(result.status, .completed)
        if let level = status.volume { XCTAssertTrue((0...100).contains(level)) }
        if let battery = status.battery { XCTAssertTrue((0...100).contains(battery)) }
        XCTAssertEqual(try JSONDecoder().decode(MacResult.self, from: Data(result.json.utf8)), result)
    }

    func testOperationInputPolicyAndBoundedOutput() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        func operation(_ script: String, _ kind: LocalOperation.Kind = .shell, returns: Bool = true) throws -> LocalOperation {
            try Data(script.utf8).write(to: url)
            return try LocalOperation(name: "Test", device: UUID(), kind: kind, target: url.path,
                                      defaultInput: nil, acceptsInput: false, returnsOutput: returns)
        }
        let closed = try operation("echo ignored", returns: false)
        XCTAssertEqual(try closed.run("unexpected").status, .denied)
        let noOutput = try closed.run(nil)
        XCTAssertEqual(noOutput.status, .completed)
        XCTAssertNil(noOutput.output)
        XCTAssertEqual(try operation("exit 7").run(nil).status, .failed)
        XCTAssertEqual(try operation("printf '%2049s' x").run(nil).status, .unknown)
        XCTAssertEqual(try operation("printf '%2048s' x").run(nil).output?.utf8.count, 2048)
        XCTAssertEqual(try operation("return 42", .appleScript).run(nil).output?.trimmingCharacters(in: .newlines), "42")
        XCTAssertEqual(try operation("print(42)", .python).run(nil).output?.trimmingCharacters(in: .newlines), "42")
    }
}
