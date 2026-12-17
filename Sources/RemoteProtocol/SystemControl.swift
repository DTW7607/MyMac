import Foundation

public enum DeviceScope: String, Codable, Sendable {
    case phone, automation, watch
}

public struct ControlIdentity: Codable, Equatable, Sendable {
    public let name: String
    public let scope: DeviceScope
    public let automationKey: Data?

    public init(name: String, scope: DeviceScope, automationKey: Data? = nil) {
        self.name = name
        self.scope = scope
        self.automationKey = automationKey
    }

    func validate() throws {
        guard (1...128).contains(name.utf8.count),
              scope == .phone ? automationKey?.count == 32 : automationKey == nil
        else { throw SecureWireError.malformed }
    }
}

public struct MacSnapshot: Codable, Sendable, Equatable {
    public enum Power: String, Codable, Sendable {
        case charging, full, battery, pluggedIn, desktop, unknown
    }
    public var wifi: Bool?
    public var ssid: String?
    public var volume: Int?
    public var battery: Int?
    public var power: Power = .unknown
    public init() {}
}

/// Reserved for decoding requests from older peers. Preset operations are retired.
public struct NetworkPreset: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var revision: UUID
    public var name: String
    public var ssid: String
    public init(name: String, ssid: String) {
        id = UUID()
        revision = UUID()
        self.name = name
        self.ssid = ssid
    }
}

public struct NearbyNetwork: Codable, Equatable, Sendable {
    public let ssid: String
    public let rssi: Int
    public let security: String
    /// Only supplied for profile-aware scans. Never contains a password.
    public let known: Bool?
    public init(ssid: String, rssi: Int, security: String, known: Bool? = nil) {
        self.ssid = ssid
        self.rssi = rssi
        self.security = security
        self.known = known
    }
}

/// Available on demand to the foreground phone. Never stored in a snapshot.
public struct NetworkDetails: Codable, Sendable, Equatable {
    public let ssid: String
    public let connected: Bool
    public var channel: Int?
    public var band: String?
    public var rssi: Int?
    public var security: String?
    public var rateMbps: Int?
    public var address: String?
    public var subnet: String?
    public var router: String?
    public var dns: [String]?

    public init(ssid: String, connected: Bool) {
        self.ssid = ssid
        self.connected = connected
    }
}

public struct ActionReference: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}

public enum MacAction: Sendable, Equatable, Codable {
    case status, lock, scan, scanKnown, presets, actions
    case knownNetworks, joinKnown(ssid: String), joinAutomatic(ssid: String)
    case networkDetails(ssid: String)
    case actionPage(after: UUID)
    case volume(percent: Int)
    case wifi(enabled: Bool)
    case join(ssid: String, password: String?)
    case connect(id: UUID)
    case save(preset: NetworkPreset, password: String?, create: Bool)
    case delete(id: UUID, revision: UUID)
    case run(id: UUID, input: String?)

    public var requiresNativeControls: Bool {
        switch self {
        case .knownNetworks, .joinKnown, .joinAutomatic, .actionPage: return true
        default: return false
        }
    }

    public func permitted(for scope: DeviceScope) -> Bool {
        switch self {
        case .save, .delete, .networkDetails: return scope == .phone
        case .scan, .scanKnown, .join, .joinAutomatic: return scope != .watch
        case .run(_, let input): return scope != .watch || input == nil
        case .status, .lock, .volume, .wifi, .connect, .presets, .actions, .knownNetworks, .joinKnown, .actionPage: return true
        }
    }

    public func validate() throws {
        func checkNetwork(_ ssid: String, _ password: String?) throws {
            guard (1...32).contains(ssid.utf8.count), !ssid.utf8.contains(0),
                  (password?.utf8.count ?? 0) <= 256, password?.utf8.contains(0) != true
            else { throw SecureWireError.malformed }
        }
        switch self {
        case .volume(let percent):
            guard (0...100).contains(percent) else { throw SecureWireError.malformed }
        case .save(let preset, let password, _):
            guard (1...64).contains(preset.name.utf8.count),
                  !preset.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { throw SecureWireError.malformed }
            try checkNetwork(preset.ssid, password)
        case .joinKnown(let ssid), .joinAutomatic(let ssid), .networkDetails(let ssid):
            try checkNetwork(ssid, nil)
        case .join(let ssid, let password):
            try checkNetwork(ssid, password)
        case .run(_, let input):
            guard (input?.utf8.count ?? 0) <= 2048 else { throw SecureWireError.oversized }
        default: break
        }
    }
}

public struct MacResult: Codable, Sendable, Equatable {
    public enum Outcome: String, Codable, Sendable {
        case completed, sent, denied, failed, unknown
    }
    public let status: Outcome
    public var reason: String?
    public var snapshot: MacSnapshot?
    public var networkDetails: NetworkDetails?
    public var networks: [NearbyNetwork]?
    public var presets: [NetworkPreset]?
    public var actions: [ActionReference]?
    public var output: String?
    public var truncated: Bool?
    public init(_ status: Outcome = .completed, _ reason: String? = nil, snapshot: MacSnapshot? = nil) {
        self.status = status
        self.reason = reason
        self.snapshot = snapshot
    }
    public static let passwordRequired = MacResult(.failed, "Enter the Wi-Fi password.")
    public static let disconnected = MacResult(.unknown, "Connection lost after sending. Check the Mac before retrying.")
    public static let unauthorized = MacResult(.denied, "Not authorized on this Mac.")
    public var summary: String { reason ?? status.rawValue.capitalized }

    public var json: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self) else { return #"{"status":"unknown"}"# }
        return String(decoding: data, as: UTF8.self)
    }
}

extension SecureMessage {
    static func encodePayload<T: Encodable>(_ tag: UInt8, _ value: T, id: UInt64? = nil) throws -> Data {
        let coder = JSONEncoder()
        coder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let payload = try coder.encode(value)
        guard payload.count <= 3000 else { throw SecureWireError.oversized }
        return Data([tag]) + (id.map(encodeID) ?? Data()) + payload
    }

    static func decodePayload<T: Codable>(_ data: Data) throws -> T {
        guard data.count <= 3000 else { throw SecureWireError.oversized }
        guard data.first == 123, data.last == 125, String(data: data, encoding: .utf8) != nil,
              let value = try? JSONDecoder().decode(T.self, from: data) else {
            throw SecureWireError.malformed
        }
        // Reject duplicate keys, unknown arguments and other ambiguous encodings.
        let encoded = try encodePayload(0, value)
        guard encoded.dropFirst().elementsEqual(data) else { throw SecureWireError.malformed }
        return value
    }
}
