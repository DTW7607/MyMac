import Foundation
import RemoteProtocol
import RemoteSecurity
import XCTest
@testable import RemoteServerCore

final class MacControlTests: XCTestCase, @unchecked Sendable {
    private final class Storage: SecureKeyStore {
        var values: [String: Data] = [:]
        var failWrites = false
        func load(_ account: String) throws -> Data? { values[account] }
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
