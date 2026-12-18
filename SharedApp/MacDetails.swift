import AppIntents
import Foundation
import RemoteProtocol

enum MacDetailOption: String, AppEnum {
    case name, hostName, model, systemVersion, build, screenWidth, screenHeight
    case volume, brightness, appearance, muted, battery, power, wifiEnabled, wifiName, locked, displayOn

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Mac Detail"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .name: "Device Name", .hostName: "Device Hostname", .model: "Device Model",
        .systemVersion: "System Version", .build: "System Build Number",
        .screenWidth: "Screen Width", .screenHeight: "Screen Height",
        .volume: "Current Volume", .brightness: "Current Brightness", .appearance: "Current Appearance",
        .muted: "Muted", .battery: "Battery Level", .power: "Power Source",
        .wifiEnabled: "Wi-Fi Enabled", .wifiName: "Wi-Fi Name",
        .locked: "Screen Locked", .displayOn: "Display On"
    ]

    var request: MacAction {
        switch self {
        case .name: .detail(field: .name)
        case .hostName: .detail(field: .hostName)
        case .model: .detail(field: .model)
        case .systemVersion: .detail(field: .systemVersion)
        case .build: .detail(field: .build)
        case .screenWidth: .detail(field: .screenWidth)
        case .screenHeight: .detail(field: .screenHeight)
        case .brightness: .detail(field: .brightness)
        case .appearance: .detail(field: .appearance)
        case .muted: .detail(field: .muted)
        case .volume, .battery, .power, .wifiEnabled, .wifiName, .locked, .displayOn: .deviceStatus
        }
    }

    func value(from result: MacResult) -> String? {
        guard result.status == .completed else { return nil }
        func yesNo(_ value: Bool) -> String { value ? String(localized: "Yes") : String(localized: "No") }
        switch self {
        case .volume: return result.snapshot?.volume.map(String.init)
        case .battery: return result.snapshot?.battery.map(String.init)
        case .power: return result.snapshot.map { localizedMessage($0.power.rawValue) }
        case .wifiEnabled: return result.snapshot?.wifi.map(yesNo)
        case .wifiName: return result.snapshot?.ssid
        case .locked: return result.screen?.locked.map(yesNo)
        case .displayOn: return result.screen?.displayOn.map(yesNo)
        case .muted: return result.output.flatMap(Bool.init).map(yesNo)
        case .appearance: return result.output.map(localizedMessage)
        default: return result.output
        }
    }
}

struct GetMacDetails: AppIntent {
    static let title: LocalizedStringResource = "Get Details of Mac"
    static let description = IntentDescription(
        "Returns the selected detail from your Mac.",
        categoryName: "Mac", searchKeywords: ["Mac Status", "Battery", "Volume", "Wi-Fi"],
        resultValueName: "Mac Detail")

    @Parameter(title: "Mac Detail", default: .name)
    var detail: MacDetailOption

    static var parameterSummary: some ParameterSummary {
        Summary("Get \(\.$detail)")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let result = await runOnMac(detail.request)
        let value = detail.value(from: result)
        let message = value ?? result.reason ?? String(localized: "Mac detail unavailable.")
        return .result(value: value ?? "", dialog: "\(message)")
    }
}
