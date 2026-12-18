import Foundation

public enum SliderChannel: UInt8, Sendable, CaseIterable {
    case volume = 0, brightness = 1
}

public enum SecureMessage: Sendable, Equatable {
    case dismissSiri
    case levelPreview(SliderChannel, percent: Int)
    case key(KeyEvent)
    case pointer(PointerEvent)
    case text(id: UInt64, value: String)
    case name(String)
    case identify(ControlIdentity)
    case request(id: UInt64, action: MacAction)
    case result(id: UInt64, value: MacResult)
    case snapshot(MacSnapshot)
    case pending
    case approved
    case revoked
    case textResult(id: UInt64, success: Bool)
    case finish
    case spotlightResults(typed: String, titles: [String])
    case spotlightWatch(Bool)
    case spotlightQuery(String)
    case textEdit(delete: Int, insert: String)

    public static let maxSpotlightRows = 8
    public static let maxSpotlightQueryBytes = 256
    public static let maxTextEditDelete = 4096
    public static let maxTextEditInsertBytes = 4096

    public func encoded() throws -> Data {
        switch self {
        case .identify(let identity):
            try identity.validate()
            return try Self.encodePayload(14, identity)
        case .request(let id, let action):
            guard id != 0 else { throw SecureWireError.malformed }
            try action.validate()
            return try Self.encodePayload(15, action, id: id)
        case .result(let id, let result):
            guard id != 0 else { throw SecureWireError.malformed }
            return try Self.encodePayload(16, result, id: id)
        case .snapshot(let state):
            return try Self.encodePayload(17, state)
        case .dismissSiri: return Data([19])
        case .levelPreview(let channel, let percent):
            guard (0...100).contains(percent) else { throw SecureWireError.malformed }
            return Data([18, channel.rawValue, UInt8(percent)])
        case .key(let event):
            return Data([1]) + event.encoded
        case .pointer(let event):
            return Data([2]) + event.encoded
        case .text(let id, let value):
            return Data([3]) + Self.encodeID(id) + (try Self.encodeString(value, limit: 4096))
        case .name(let value):
            return Data([4]) + (try Self.encodeString(value, limit: 128))
        case .pending: return Data([5])
        case .approved: return Data([6])
        case .revoked: return Data([7])
        case .textResult(let id, let success):
            return Data([8]) + Self.encodeID(id) + Data([success ? 1 : 0])
        case .finish: return Data([9])
        case .spotlightResults(let typed, let titles):
            guard titles.count <= Self.maxSpotlightRows else { throw SecureWireError.oversized }
            return try ([typed] + titles).reduce(Data([10, UInt8(titles.count)])) {
                let bytes = Data($1.utf8)
                guard bytes.count <= Int(UInt16.max) else { throw SecureWireError.oversized }
                return $0 + Data([UInt8(bytes.count >> 8), UInt8(bytes.count & 0xff)]) + bytes
            }
        case .spotlightWatch(let isOn): return Data([11, isOn ? 1 : 0])
        case .spotlightQuery(let query):
            // Unlike other strings, empty is valid: it clears the Mac's field.
            guard query.utf8.count <= Self.maxSpotlightQueryBytes else { throw SecureWireError.oversized }
            return Data([12]) + Data(query.utf8)
        case .textEdit(let delete, let insert):
            let bytes = Data(insert.utf8)
            guard delete >= 0, delete <= Self.maxTextEditDelete,
                  bytes.count <= Self.maxTextEditInsertBytes else { throw SecureWireError.oversized }
            guard delete > 0 || !bytes.isEmpty else { throw SecureWireError.malformed }
            return Data([13, UInt8(delete >> 8), UInt8(delete & 0xff)]) + bytes
        }
    }

    public init(wire: Data) throws {
        let bytes = [UInt8](wire)
        guard let tag = bytes.first else { throw SecureWireError.malformed }
        let payload = Data(bytes.dropFirst())
        switch tag {
        case 14:
            let identity: ControlIdentity = try Self.decodePayload(payload)
            try identity.validate()
            self = .identify(identity)
        case 15, 16:
            guard bytes.count > 9 else { throw SecureWireError.malformed }
            let id = Self.decodeID(bytes[1..<9])
            guard id != 0 else { throw SecureWireError.malformed }
            if tag == 15 {
                let action: MacAction = try Self.decodePayload(Data(bytes[9...]))
                try action.validate()
                self = .request(id: id, action: action)
            } else {
                self = .result(id: id, value: try Self.decodePayload(Data(bytes[9...])))
            }
        case 19:
            guard bytes.count == 1 else { throw SecureWireError.malformed }
            self = .dismissSiri
        case 18:
            guard bytes.count == 3, let channel = SliderChannel(rawValue: bytes[1]), bytes[2] <= 100
            else { throw SecureWireError.malformed }
            self = .levelPreview(channel, percent: Int(bytes[2]))
        case 17:
            self = .snapshot(try Self.decodePayload(payload))
        case 1:
            guard bytes.count == 3, bytes[2] <= 1, let event = KeyEvent(wire: payload)
            else { throw SecureWireError.malformed }
            self = .key(event)
        case 2:
            guard let event = PointerEvent(wire: payload) else { throw SecureWireError.malformed }
            self = .pointer(event)
        case 3:
            guard bytes.count > 9 else { throw SecureWireError.malformed }
            self = .text(
                id: Self.decodeID(bytes[1..<9]),
                value: try Self.decodeString(Data(bytes[9...]), limit: 4096)
            )
        case 4:
            self = .name(try Self.decodeString(payload, limit: 128))
        case 5, 6, 7, 9:
            guard bytes.count == 1 else { throw SecureWireError.malformed }
            switch tag {
            case 5: self = .pending
            case 6: self = .approved
            case 7: self = .revoked
            default: self = .finish
            }
        case 8:
            guard bytes.count == 10, bytes[9] <= 1 else { throw SecureWireError.malformed }
            self = .textResult(id: Self.decodeID(bytes[1..<9]), success: bytes[9] == 1)
        case 10:
            guard bytes.count >= 4, bytes[1] <= UInt8(Self.maxSpotlightRows) else { throw SecureWireError.malformed }
            var offset = 2
            var strings: [String] = []
            for _ in 0...Int(bytes[1]) {
                guard offset + 2 <= bytes.count else { throw SecureWireError.malformed }
                let end = offset + 2 + (Int(bytes[offset]) << 8 | Int(bytes[offset + 1]))
                guard end <= bytes.count, let value = String(bytes: bytes[(offset + 2)..<end], encoding: .utf8)
                else { throw SecureWireError.malformed }
                strings.append(value)
                offset = end
            }
            guard offset == bytes.count else { throw SecureWireError.malformed }
            self = .spotlightResults(typed: strings[0], titles: Array(strings.dropFirst()))
        case 11:
            guard bytes.count == 2, bytes[1] <= 1 else { throw SecureWireError.malformed }
            self = .spotlightWatch(bytes[1] == 1)
        case 12:
            guard bytes.count <= 1 + Self.maxSpotlightQueryBytes else { throw SecureWireError.oversized }
            guard let value = String(data: payload, encoding: .utf8) else { throw SecureWireError.malformed }
            self = .spotlightQuery(value)
        case 13:
            guard bytes.count >= 3 else { throw SecureWireError.malformed }
            let delete = Int(bytes[1]) << 8 | Int(bytes[2])
            guard delete <= Self.maxTextEditDelete, bytes.count - 3 <= Self.maxTextEditInsertBytes
            else { throw SecureWireError.oversized }
            guard delete > 0 || bytes.count > 3,
                  let insert = String(bytes: bytes[3...], encoding: .utf8) else { throw SecureWireError.malformed }
            self = .textEdit(delete: delete, insert: insert)
        default:
            throw SecureWireError.malformed
        }
    }

    static func encodeID(_ id: UInt64) -> Data {
        Data(stride(from: 56, through: 0, by: -8).map { UInt8(truncatingIfNeeded: id >> $0) })
    }

    private static func decodeID(_ bytes: ArraySlice<UInt8>) -> UInt64 {
        bytes.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }

    private static func encodeString(_ value: String, limit: Int) throws -> Data {
        let data = Data(value.utf8)
        guard !data.isEmpty else { throw SecureWireError.malformed }
        guard data.count <= limit else { throw SecureWireError.oversized }
        return data
    }

    private static func decodeString(_ data: Data, limit: Int) throws -> String {
        guard !data.isEmpty else { throw SecureWireError.malformed }
        guard data.count <= limit else { throw SecureWireError.oversized }
        guard let value = String(data: data, encoding: .utf8) else { throw SecureWireError.malformed }
        return value
    }
}