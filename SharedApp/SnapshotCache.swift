import Foundation
import RemoteProtocol

struct SnapshotCache: Codable, Sendable {
    let name: String
    let state: MacSnapshot
    let time: Date
    let locked: Bool?

    // A volume-only change still updates app controls, but needs no widget reload.
    func hasSameWidgetContent(as other: Self) -> Bool {
        name == other.name && locked == other.locked &&
        state.wifi == other.state.wifi && state.ssid == other.state.ssid &&
        state.battery == other.state.battery && state.power == other.state.power
    }

    var lockText: String {
        switch locked {
        case true: String(localized: "Locked")
        case false: String(localized: "Unlocked")
        case nil: String(localized: "Lock unknown")
        }
    }
    var lockIcon: String {
        switch locked {
        case true: "lock.fill"
        case false: "lock.open.fill"
        case nil: "questionmark.circle"
        }
    }
    var wifiIcon: String { state.wifi == false ? "wifi.slash" : "wifi" }

    var wifi: String {
        if state.wifi == false { return String(localized: "Wi-Fi Off") }
        return state.ssid ?? (state.wifi == true ? String(localized: "Wi-Fi On") : String(localized: "Wi-Fi —"))
    }
    var sound: String { state.volume.map { "\($0)%" } ?? "—" }
    var battery: String {
        if state.power == .desktop { return String(localized: "AC") }
        return state.battery.map { "\($0)%" } ?? "—"
    }
    var powerIcon: String {
        switch state.power {
        case .charging, .pluggedIn, .full: "battery.100percent.bolt"
        case .desktop: "powerplug"
        case .unknown: "questionmark.circle"
        case .battery: "battery.\(min(4, max(0, (state.battery ?? 0) / 25)) * 25)percent"
        }
    }

    static var latest: SnapshotCache? {
        get {
            guard let bytes = storage?.data(forKey: "snapshot") else { return nil }
            return try? JSONDecoder().decode(Self.self, from: bytes)
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                storage?.set(data, forKey: "snapshot")
            } else { storage?.removeObject(forKey: "snapshot") }
        }
    }

    private static var storage: UserDefaults? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "LazyStatusGroup") as? String,
              group.hasPrefix("group.") else { return nil }
        return UserDefaults(suiteName: group)
    }
}
