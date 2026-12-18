import CryptoKit
import Foundation
import RemoteProtocol
import RemoteSecurity
@testable import RemoteServerCore
import XCTest

final class SecureInputDecoderTests: XCTestCase {
    private func sessions() throws -> (SecureSession, SecureSession) {
        let client = Curve25519.KeyAgreement.PrivateKey()
        let server = Curve25519.KeyAgreement.PrivateKey()
        return (
            SecureSession(sharedSecret: try client.sharedSecretFromKeyAgreement(with: server.publicKey), transcript: Data("decoder test".utf8), role: .client),
            SecureSession(sharedSecret: try server.sharedSecretFromKeyAgreement(with: client.publicKey), transcript: Data("decoder test".utf8), role: .server)
        )
    }

    func testDismissSiriIsAnEmptyControlOnlySignal() throws {
        let message = SecureMessage.dismissSiri
        XCTAssertEqual(try message.encoded(), Data([19]))
        XCTAssertEqual(try SecureMessage(wire: Data([19])), message)
        XCTAssertThrowsError(try SecureMessage(wire: Data([19, 1])))
        var (client, server) = try sessions()
        let invalid = try client.seal(message.encoded(), lane: .clientInput)
        XCTAssertThrowsError(try SecureInputDecoder.decode(invalid, session: &server, approved: true))
        let record = try client.seal(message.encoded(), lane: .clientControl)
        XCTAssertEqual(try SecureMessage(wire: server.open(record, lane: .clientControl)), message)
        XCTAssertThrowsError(try server.open(record, lane: .clientControl))
    }

    func testLevelPreviewIsBoundedAndUsesApprovedInputOnly() throws {
        var (client, server) = try sessions()
        for channel in SliderChannel.allCases {
            for percent in [0, 37, 100] {
                let message = SecureMessage.levelPreview(channel, percent: percent)
                XCTAssertEqual(try message.encoded(), Data([18, channel.rawValue, UInt8(percent)]))
                let record = try client.seal(message.encoded(), lane: .clientInput)
                XCTAssertThrowsError(try SecureInputDecoder.decode(record, session: &server, approved: false))
                XCTAssertEqual(try SecureInputDecoder.decode(record, session: &server, approved: true), message)
                XCTAssertThrowsError(try SecureInputDecoder.decode(record, session: &server, approved: true))
            }
            for percent in [-1, 101] {
                XCTAssertThrowsError(try SecureMessage.levelPreview(channel, percent: percent).encoded())
            }
        }
        for bytes: [UInt8] in [[18], [18, 0], [18, 2, 0], [18, 1, 101], [18, 0, 5, 1]] {
            XCTAssertThrowsError(try SecureMessage(wire: Data(bytes)))
        }
        let other = try client.seal(Data([18, 1, 50]), lane: .clientControl)
        XCTAssertThrowsError(try SecureInputDecoder.decode(other, session: &server, approved: true))
    }

    func testApprovalRequiredAndRevocationBlocksInput() throws {
        var (client, server) = try sessions()
        let key = SecureMessage.key(KeyEvent(command: .up, isDown: true))
        let record = try client.seal(key.encoded(), lane: .clientInput)
        XCTAssertThrowsError(try SecureInputDecoder.decode(record, session: &server, approved: false))
        XCTAssertEqual(try SecureInputDecoder.decode(record, session: &server, approved: true), key)
        let next = try client.seal(key.encoded(), lane: .clientInput)
        XCTAssertThrowsError(try SecureInputDecoder.decode(next, session: &server, approved: false))
    }

    func testOnlyValidEncryptedInputCanReachDispatcher() throws {
        var (client, server) = try sessions()
        let text = SecureMessage.text(id: 1, value: "\u{1F680} text")
        let valid = try client.seal(text.encoded(), lane: .clientInput)
        XCTAssertThrowsError(try SecureInputDecoder.decode(KeyEvent(command: .up, isDown: true).encoded, session: &server, approved: true))
        var tampered = valid
        tampered[tampered.count - 1] ^= 1
        XCTAssertThrowsError(try SecureInputDecoder.decode(tampered, session: &server, approved: true))
        XCTAssertEqual(try SecureInputDecoder.decode(valid, session: &server, approved: true), text)
        XCTAssertThrowsError(try SecureInputDecoder.decode(valid, session: &server, approved: true))
        let invalid = try client.seal(Data([3, 0, 0, 0, 0, 0, 0, 0, 2, 0xFF]), lane: .clientInput)
        XCTAssertThrowsError(try SecureInputDecoder.decode(invalid, session: &server, approved: true))
    }

    func testSpotlightQueryAcceptedOnInputLaneOnly() throws {
        var (client, server) = try sessions()
        let query = SecureMessage.spotlightQuery("caf\u{e9}")
        let valid = try client.seal(query.encoded(), lane: .clientInput)
        XCTAssertEqual(try SecureInputDecoder.decode(valid, session: &server, approved: true), query)
        let empty = try client.seal(SecureMessage.spotlightQuery("").encoded(), lane: .clientInput)
        XCTAssertEqual(try SecureInputDecoder.decode(empty, session: &server, approved: true), .spotlightQuery(""))
        let control = try client.seal(query.encoded(), lane: .clientControl)
        XCTAssertThrowsError(try SecureInputDecoder.decode(control, session: &server, approved: true))
        let oversized = try client.seal(Data([12]) + Data(repeating: 0x61, count: 257), lane: .clientInput)
        XCTAssertThrowsError(try SecureInputDecoder.decode(oversized, session: &server, approved: true))
    }

    func testControlMessagesCannotBecomeInput() throws {
        var (client, server) = try sessions()
        for control in [SecureMessage.approved, .pending, .revoked, .finish, .name("Phone"), .textResult(id: 1, success: true),
                        .identify(.init(name: "Watch", scope: .watch)), .request(id: 1, action: .lock),
                        .result(id: 1, value: MacResult()), .snapshot(MacSnapshot())] {
            let record = try client.seal(control.encoded(), lane: .clientInput)
            XCTAssertThrowsError(try SecureInputDecoder.decode(record, session: &server, approved: true))
        }
        let pointer = SecureMessage.pointer(.move(dx: 1, dy: -1))
        let valid = try client.seal(pointer.encoded(), lane: .clientInput)
        XCTAssertEqual(try SecureInputDecoder.decode(valid, session: &server, approved: true), pointer)
    }

    func testTextEditAcceptedOnInputLaneOnly() throws {
        var (client, server) = try sessions()
        let edit = SecureMessage.textEdit(delete: 2, insert: "ok\n")
        let valid = try client.seal(edit.encoded(), lane: .clientInput)
        XCTAssertEqual(try SecureInputDecoder.decode(valid, session: &server, approved: true), edit)
        let control = try client.seal(edit.encoded(), lane: .clientControl)
        XCTAssertThrowsError(try SecureInputDecoder.decode(control, session: &server, approved: true))
        let bad = try client.seal(Data([13, 0, 0]), lane: .clientInput)
        XCTAssertThrowsError(try SecureInputDecoder.decode(bad, session: &server, approved: true))
    }
}
