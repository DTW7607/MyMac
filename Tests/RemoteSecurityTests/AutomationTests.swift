import CryptoKit
import Foundation
import RemoteProtocol
import XCTest
@testable import RemoteSecurity

final class AutomationTests: XCTestCase {
    private final class Store: SecureKeyStore {
        var values: [String: Data] = [:]
        func load(_ account: String) throws -> Data? { values[account] }
        func save(_ data: Data, account: String) throws { values[account] = data }
        func delete(_ account: String) throws { values.removeValue(forKey: account) }
    }
    private func key() -> Data { Curve25519.Signing.PrivateKey().publicKey.rawRepresentation }

    func testEnrollmentRequiresExplicitActivationAndMatchingPins() throws {
        let storage = Store()
        let store = AutomationStore(store: storage)
        let mac = key(), phone = key(), id = UUID()
        XCTAssertThrowsError(try store.credential(id))
        let alias = try store.enroll(id, mac: mac, owner: phone)
        XCTAssertThrowsError(try store.credential(id))
        XCTAssertThrowsError(try store.activate(id, mac: key()))
        try store.activate(id, mac: mac)
        XCTAssertNotEqual(alias, phone)
        XCTAssertEqual(try store.credential(id).identity.publicKey.rawRepresentation, alias)
        XCTAssertEqual(try store.credential(id).pin, mac)
        XCTAssertThrowsError(try store.enroll(id, mac: key(), owner: phone))
        XCTAssertThrowsError(try store.enroll(id, mac: mac, owner: key()))
        try store.forget(id)
        XCTAssertThrowsError(try store.credential(id))
        storage.values[id.uuidString] = Data("corrupt".utf8)
        XCTAssertThrowsError(try store.enroll(id, mac: mac, owner: phone))
    }

    func testNoScopeEscalationOrAliasReuse() throws {
        let store = PeerTrustStore(store: Store())
        let phone = key(), alias = key(), watch = key(), transport = UUID()
        let profile = ControlIdentity(name: "phone", scope: .phone, automationKey: alias)
        let owner = try store.approve(publicKey: phone, name: "phone", transportID: transport, profile: profile)
        XCTAssertEqual(try store.peer(for: transport)?.automationKey, alias)
        XCTAssertThrowsError(try store.approve(publicKey: alias, name: "other", transportID: UUID()))
        XCTAssertThrowsError(try store.approve(publicKey: key(), name: "phone", transportID: UUID(), profile: profile))
        XCTAssertThrowsError(try store.approve(publicKey: phone, name: "phone", transportID: transport,
                                               profile: .init(name: "phone", scope: .phone, automationKey: key())))
        _ = try store.approve(publicKey: watch, name: "watch", transportID: UUID(), profile: .init(name: "watch", scope: .watch))
        XCTAssertThrowsError(try store.approve(publicKey: watch, name: "watch", transportID: nil))
        try store.forget(owner.id)
        XCTAssertNil(try store.peer(for: transport))
        XCTAssertEqual(try store.peer(publicKey: watch)?.scope, .watch)
    }

    func testAutomationHandshakeAndEncryptedResultAtMinimumMTU() throws {
        let alias = Curve25519.Signing.PrivateKey(), mac = Curve25519.Signing.PrivateKey()
        let client = SecureHandshake(identity: alias, role: .client, pinnedPeer: mac.publicKey.rawRepresentation, automation: true)
        let server = SecureHandshake(identity: mac, role: .server, pinnedPeer: alias.publicKey.rawRepresentation, automation: true)
        let hello = try client.start()
        XCTAssertEqual(Array(hello.prefix(2)), [2,4])
        XCTAssertThrowsError(try SecureHandshake(identity: mac, role: .server).receiveClientHello(hello))
        XCTAssertThrowsError(try SecureHandshake(identity: alias, role: .client, automation: true).start())
        let finish = try client.receiveServerHello(server.receiveClientHello(hello))
        try client.receiveServerFinish(server.receiveClientFinish(finish))
        var c = try client.takeSession(), s = try server.takeSession()
        let request = SecureMessage.request(id: 17, action: .join(ssid: "home", password: "private-password"))
        let record = try c.seal(request.encoded(), lane: .clientControl)
        XCTAssertNil(record.range(of: Data("private-password".utf8)))
        XCTAssertThrowsError(try s.open(record, lane: .clientInput))
        XCTAssertEqual(try SecureMessage(wire: s.open(record, lane: .clientControl)), request)
        XCTAssertThrowsError(try s.open(record, lane: .clientControl))
        var response = MacResult()
        response.output = String(repeating: "a", count: 2048)
        let value = SecureMessage.result(id: 17, value: response)
        let fragments = try SecureFrame.fragment(s.seal(value.encoded(), lane: .serverControl),
                                                  kind: .encryptedControl, id: 24, mtu: 20)
        XCTAssertLessThan(fragments.reduce(0) { $0 + $1.count }, 16384)
        var assembler = SecureFrameAssembler()
        for frame in fragments {
            if let part = try assembler.accept(frame, now: 1) {
                XCTAssertEqual(try SecureMessage(wire: c.open(part.data, lane: .serverControl)), value)
            }
        }
    }
}
