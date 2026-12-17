import CryptoKit
import Foundation

/// A background connection can authenticate to an already pinned Mac only.
/// Never read or copy the foreground signing key into this store.
public final class AutomationStore {
    private struct Entry: Codable {
        let mac: Data
        let key: Data
        let owner: Data
        var approved: Bool
    }

    private let store: any SecureKeyStore

    public init(store: any SecureKeyStore = KeychainSecureKeyStore(
        service: "com.altay.lazyremote.automation.v1", background: true
    )) {
        self.store = store
    }

    private func load(_ id: UUID) throws -> Entry? {
        guard let bytes = try store.load(id.uuidString) else { return nil }
        let entry = try JSONDecoder().decode(Entry.self, from: bytes)
        guard entry.mac.count == 32, entry.owner.count == 32, entry.key.count == 32 else {
            throw SecureError.malformedMessage
        }
        return entry
    }

    public func enroll(_ id: UUID, mac: Data, owner: Data) throws -> Data {
        guard mac.count == 32, owner.count == 32 else { throw SecureError.malformedMessage }
        if let entry = try load(id) {
            guard entry.mac == mac, entry.owner == owner else { throw SecureError.identityChanged }
            return try Curve25519.Signing.PrivateKey(rawRepresentation: entry.key).publicKey.rawRepresentation
        }
        let key = Curve25519.Signing.PrivateKey()
        let entry = Entry(mac: mac, key: key.rawRepresentation, owner: owner, approved: false)
        try store.save(JSONEncoder().encode(entry), account: id.uuidString)
        return key.publicKey.rawRepresentation
    }

    public func activate(_ id: UUID, mac: Data) throws {
        guard var entry = try load(id), entry.mac == mac else { throw SecureError.identityChanged }
        if !entry.approved {
            entry.approved = true
            try store.save(JSONEncoder().encode(entry), account: id.uuidString)
        }
    }

    public func credential(_ id: UUID) throws -> (identity: Curve25519.Signing.PrivateKey, pin: Data) {
        guard let entry = try load(id), entry.approved else { throw SecureError.wrongPhase }
        return (try Curve25519.Signing.PrivateKey(rawRepresentation: entry.key), entry.mac)
    }

    public func forget(_ id: UUID) throws { try store.delete(id.uuidString) }
}

public func pairingCode(client: Data, server: Data) -> String {
    SHA256.hash(data: client + server).prefix(5).map { String(format: "%02X", $0) }.joined()
}
