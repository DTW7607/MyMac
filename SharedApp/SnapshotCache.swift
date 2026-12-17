import Foundation
import RemoteProtocol

struct SnapshotCache: Codable, Sendable {
    let name: String
    let state: MacSnapshot
    let time: Date
    // Mac sends an authenticated heartbeat at least once every five minutes.
    // An older cache without this field is offline until a new snapshot arrives.
    var onlineUntil: Date?

    static func received(name: String, state: MacSnapshot, at date: Date = .now) -> Self {
        Self(name: name, state: state, time: date, onlineUntil: date.addingTimeInterval(360))
    }

    func isOnline(at date: Date) -> Bool {
        guard let onlineUntil else { return false }
        return date >= time && date < onlineUntil
    }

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
        case .charging: "battery.100percent.bolt"
        case .desktop, .pluggedIn: "powerplug"
        case .full: "battery.100percent"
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
