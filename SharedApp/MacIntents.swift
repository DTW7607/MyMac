import AppIntents
import Foundation
import RemoteProtocol

private func runOnMac(_ action: MacAction) async -> MacResult {
    var result = await SystemController.shared.request(action)
    result.reason = result.reason.map(localizedMessage)
    return result
}

struct ReadMacStatus: AppIntent {
    static let title: LocalizedStringResource = "Get Mac Status"
    static let description = IntentDescription(
        "Gets your Mac’s screen lock, display, Wi-Fi, volume and battery status.",
        categoryName: "Mac", searchKeywords: ["Battery", "Volume", "Wi-Fi"], resultValueName: "Mac Status")

    func perform() async throws -> some IntentResult & ReturnsValue<MacStatusValue> & ProvidesDialog {
        let result = await runOnMac(.deviceStatus)
        guard let state = result.snapshot else {
            return .result(value: MacStatusValue(result), dialog: "\(result.summary)")
        }
        var details: [String] = []
        if let enabled = state.wifi {
            details.append(enabled ? String(localized: "Wi-Fi On") : String(localized: "Wi-Fi Off"))
        }
        if let volume = state.volume { details.append(String(localized: "Volume \(volume)%")) }
        if let battery = state.battery { details.append(String(localized: "Battery \(battery)%")) }
        let summary = details.isEmpty ? String(localized: "Mac status unavailable.") : details.formatted(.list(type: .and))
        return .result(value: MacStatusValue(result), dialog: "\(summary)")
    }
}

struct LockMac: AppIntent {
    static let title: LocalizedStringResource = "Lock Mac"
    static let description = IntentDescription(
        "Locks the screen on your Mac.", categoryName: "Mac",
        searchKeywords: ["Lock Screen"], resultValueName: "Lock Result")

    func perform() async throws -> some IntentResult & ReturnsValue<MacActionValue> & ProvidesDialog {
        let result = await runOnMac(.lock)
        return .result(value: MacActionValue(result), dialog: "\(result.summary)")
    }
}

struct SetMacVolume: AppIntent {
    static let title: LocalizedStringResource = "Set Mac Volume"
    static let description = IntentDescription(
        "Sets your Mac’s output volume to a percentage.", categoryName: "Sound",
        searchKeywords: ["Volume", "Speaker"], resultValueName: "Volume Result")
    @Parameter(title: "Volume (%)", default: 30, controlStyle: .field, inclusiveRange: (0, 100))
    var percent: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Set Mac volume to \(\.$percent)%")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<MacVolumeValue> {
        .result(value: MacVolumeValue(await runOnMac(.volume(percent: percent))))
    }
}

struct SetMacWiFi: AppIntent {
    static let title: LocalizedStringResource = "Set Mac Wi-Fi"
    static let description = IntentDescription(
        "Turns Wi-Fi on or off on your Mac.", categoryName: "Wi-Fi",
        searchKeywords: ["Network"], resultValueName: "Wi-Fi Result")
    @Parameter(title: "Wi-Fi", default: true, displayName: .init(true: "Turn On", false: "Turn Off"))
    var enabled: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$enabled) Wi-Fi on Mac")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<MacWiFiValue> {
        .result(value: MacWiFiValue(await runOnMac(.wifi(enabled: enabled))))
    }
}

struct OperationOption: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Mac Shortcut or Script"
    static let defaultQuery = OperationQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct OperationQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [OperationOption] {
        // Resolving a saved action must not initiate an extra Bluetooth session.
        let names = await SystemController.shared.actions
        return identifiers.compactMap { value in
            guard let id = UUID(uuidString: value) else { return nil }
            let name = names.first { $0.id == id }?.name ?? String(localized: "Mac Shortcut or Script")
            return OperationOption(id: value, name: name)
        }
    }

    func suggestedEntities() async throws -> [OperationOption] {
        let result = await SystemController.shared.request(.actions)
        return (result.actions ?? []).map { OperationOption(id: $0.id.uuidString, name: $0.name) }
    }

    func entities(matching string: String) async throws -> [OperationOption] {
        let cached = await SystemController.shared.actions
        let options: [OperationOption]
        if cached.isEmpty {
            options = try await suggestedEntities()
        } else {
            options = cached.map { OperationOption(id: $0.id.uuidString, name: $0.name) }
        }
        return options.filter { string.isEmpty || $0.name.localizedStandardContains(string) }
    }
}

struct RunMacOperation: AppIntent {
    static let title: LocalizedStringResource = "Run Mac Shortcut or Script"
    static let description = IntentDescription(
        "Runs a shortcut or an approved script on your Mac and returns its output.",
        categoryName: "Mac", searchKeywords: ["Shortcuts", "Script"], resultValueName: "Action Result")
    @Parameter(title: "Mac Shortcut or Script", requestValueDialog: "What would you like to run on your Mac?")
    var operation: OperationOption
    #if os(iOS)
    @Parameter(title: "Input", description: "Optional text to pass to the shortcut or script.")
    var input: String?
    #endif

    static var parameterSummary: some ParameterSummary {
        #if os(iOS)
        Summary("Run \(\.$operation) on Mac") { \.$input }
        #else
        Summary("Run \(\.$operation) on Mac")
        #endif
    }

    func perform() async throws -> some IntentResult & ReturnsValue<MacActionValue> {
        guard let id = UUID(uuidString: operation.id) else {
            return .result(value: MacActionValue(MacResult(.denied, localizedMessage(MacResult.unauthorized.summary))))
        }
        #if os(watchOS)
        let input: String? = nil
        #endif
        return .result(value: MacActionValue(await runOnMac(.run(id: id, input: input))))
    }
}

#if os(iOS)
struct ScanMacNetworks: AppIntent {
    static let title: LocalizedStringResource = "Scan Wi-Fi Networks Near Mac"
    static let description = IntentDescription(
        "Finds nearby Wi-Fi networks and identifies those your Mac knows.",
        categoryName: "Wi-Fi", searchKeywords: ["Network", "Hotspot"], resultValueName: "Nearby Networks")

    func perform() async throws -> some IntentResult & ReturnsValue<MacScanValue> {
        .result(value: MacScanValue(await runOnMac(.scanKnown)))
    }
}

struct ConnectMacNetwork: AppIntent {
    static let title: LocalizedStringResource = "Connect Mac to Wi-Fi Network"
    static let description = IntentDescription(
        "Connects your Mac to a Wi-Fi network or personal hotspot.",
        categoryName: "Wi-Fi", searchKeywords: ["Hotspot", "Network"], resultValueName: "Connection Result")
    @Parameter(title: "Network name", requestValueDialog: "Which network should your Mac join?")
    var ssid: String
    @Parameter(title: "Password", description: "Leave blank for saved or open networks. Sharing this shortcut may share the password.",
               inputConnectionBehavior: .never)
    var password: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Connect Mac to \(\.$ssid)") { \.$password }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<MacWiFiValue> {
        let action: MacAction = if let password, !password.isEmpty {
            .join(ssid: ssid, password: password)
        } else { .joinAutomatic(ssid: ssid) }
        return .result(value: MacWiFiValue(await runOnMac(action)))
    }
}
#endif

struct RemoteShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ReadMacStatus(), phrases: [
            "Check my Mac with \(.applicationName)", "Get Mac status with \(.applicationName)"
        ], shortTitle: "Get Mac Status", systemImageName: "desktopcomputer")
        AppShortcut(intent: LockMac(), phrases: [
            "Lock my Mac with \(.applicationName)", "Lock my Mac screen with \(.applicationName)"
        ], shortTitle: "Lock Mac", systemImageName: "lock")
    }
}
