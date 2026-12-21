import Foundation
import RemoteProtocol

/// Use SSID bytes, including for canonically equivalent Unicode names.
public struct WiFiNetworks: Sendable {
    public let current: String?
    public let hotspots: [String]
    public let savedHotspots: [NearbyNetwork]
    public let known: [NearbyNetwork]
    public let others: [NearbyNetwork]
    private let scans: [Data: NearbyNetwork]

    public init(current: String?, nearby: [NearbyNetwork], hotspots: [String] = []) {
        self.current = current
        let connected = current.map { Data($0.utf8) }
        var seen = Set<Data>()
        if let connected { seen.insert(connected) }
        self.hotspots = hotspots.filter { !$0.isEmpty && seen.insert(Data($0.utf8)).inserted }
        let remaining = nearby.filter { seen.insert(Data($0.ssid.utf8)).inserted }
        let saved = remaining.filter { $0.known == true }
        savedHotspots = saved.filter { $0.personalHotspot == true && $0.security != "open" }
        known = saved.filter { $0.personalHotspot != true || $0.security == "open" }
        others = remaining.filter { $0.known != true }
        scans = Dictionary(nearby.map { (Data($0.ssid.utf8), $0) }, uniquingKeysWith: { first, _ in first })
    }

    public static func scanAction(includeProfiles: Bool, instant: Bool, known: Bool) -> MacAction {
        if instant { return includeProfiles ? .scanWiFiProfiles : .scanWiFi }
        return known ? .scanKnown : .scan
    }

    /// Only an unknown personal network goes directly to password entry.
    /// A known network must fail closed if its Mac profile has since changed.
    public static func joinAction(for scan: NearbyNetwork) -> MacAction? {
        if scan.known == true { return .joinKnown(ssid: scan.ssid) }
        switch scan.security {
        case "open": return .join(ssid: scan.ssid, password: "")
        case "Enterprise": return .joinAutomatic(ssid: scan.ssid)
        default: return nil
        }
    }

    public func details(for ssid: String) -> NearbyNetwork? {
        scans[Data(ssid.utf8)]
    }
}

/// A scan can return hotspots and a warning while the Mac radio starts.
/// Keep that warning tied to the scan, separate from join and power errors.
public struct WiFiScan: Sendable {
    public private(set) var nearby: [NearbyNetwork] = []
    public private(set) var hotspots: [String] = []
    public private(set) var truncated = false
    private var reason: String?

    public init() {}

    public mutating func update(_ result: MacResult) {
        reason = result.reason
        guard let networks = result.networks else { return }
        nearby = networks
        hotspots = result.hotspots ?? []
        truncated = result.truncated == true
    }

    public func warning(current: String?) -> String? {
        if current?.isEmpty == false && reason == "Turn on Wi-Fi and allow Location on the Mac." {
            return nil
        }
        return reason
    }
}
