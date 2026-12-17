import Foundation
import RemoteProtocol

/// Use SSID bytes, including for canonically equivalent Unicode names.
public struct WiFiNetworks: Sendable {
    public let current: String?
    public let known: [NearbyNetwork]
    public let others: [NearbyNetwork]
    private let scans: [Data: NearbyNetwork]

    public init(current: String?, nearby: [NearbyNetwork]) {
        self.current = current
        let connected = current.map { Data($0.utf8) }
        var seen = Set<Data>()
        if let connected { seen.insert(connected) }
        let remaining = nearby.filter { seen.insert(Data($0.ssid.utf8)).inserted }
        known = remaining.filter { $0.known == true }
        others = remaining.filter { $0.known != true }
        scans = Dictionary(nearby.map { (Data($0.ssid.utf8), $0) }, uniquingKeysWith: { first, _ in first })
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
