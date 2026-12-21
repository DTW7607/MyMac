import Foundation
import XCTest
@testable import RemoteProtocol

final class SystemControlTests: XCTestCase {
    func testControlTagsAndBoundedPayloadRoundTrips() throws {
        let profile = ControlIdentity(name: "Phone", scope: .phone, automationKey: Data(repeating: 7, count: 32))
        var snapshot = MacSnapshot()
        snapshot.power = .pluggedIn
        snapshot.volume = 30
        snapshot.ssid = "家庭网络"
        let preset = NetworkPreset(name: "家", ssid: "家庭网络")
        let actions: [MacAction] = [.status, .lock, .scan, .scanKnown, .knownNetworks, .joinKnown(ssid: "Home"),
            .actionPage(after: UUID()), .joinAutomatic(ssid: "Guest"), .wifi(enabled: false), .presets, .actions,
            .volume(percent: 30), .join(ssid: "新网络", password: "safe-test"),
            .save(preset: preset, password: nil, create: true), .delete(id: preset.id, revision: preset.revision),
            .connect(id: preset.id), .run(id: UUID(), input: #"{"name":"hello"}"#)]
        for action in actions {
            let message = SecureMessage.request(id: 0x0102030405060708, action: action)
            let data = try message.encoded()
            XCTAssertEqual(Array(data.prefix(9)), [15,1,2,3,4,5,6,7,8])
            XCTAssertEqual(try SecureMessage(wire: data), message)
        }
        let messages: [SecureMessage] = [.identify(profile), .identify(.init(name: "watch", scope: .watch)),
            .result(id: 1, value: MacResult(.completed, snapshot: snapshot)), .snapshot(snapshot)]
        for (tag, message) in zip([14, 14, 16, 17] as [UInt8], messages) {
            let data = try message.encoded()
            XCTAssertEqual(data.first, tag)
            XCTAssertEqual(try SecureMessage(wire: (Data([0]) + data).dropFirst()), message)
            XCTAssertThrowsError(try SecureMessage(wire: data + Data([0])))
        }
    }

    func testInvalidParametersRejectedOnBothEnds() throws {
        for action: MacAction in [.volume(percent: -1), .volume(percent: 101),
            .networkDetails(ssid: ""), .networkDetails(ssid: "bad\0"), .joinKnown(ssid: ""), .joinAutomatic(ssid: "bad\0"), .join(ssid: "", password: nil), .join(ssid: String(repeating: "哈", count: 11), password: nil),
            .join(ssid: "x", password: "bad\0input"), .run(id: UUID(), input: String(repeating: "z", count: 2049))] {
            XCTAssertThrowsError(try SecureMessage.request(id: 1, action: action).encoded())
            let wire = try SecureMessage.encodePayload(15, action, id: 1)
            XCTAssertThrowsError(try SecureMessage(wire: wire))
        }
        XCTAssertThrowsError(try SecureMessage.request(id: 0, action: .status).encoded())
        XCTAssertThrowsError(try SecureMessage.identify(.init(name: "name", scope: .phone)).encoded())
        XCTAssertThrowsError(try SecureMessage.identify(.init(name: "watch", scope: .watch, automationKey: Data())).encoded())
        for tag in 14...17 {
            XCTAssertThrowsError(try SecureMessage(wire: Data([UInt8(tag)])))
        }
    }

    func testRejectAmbiguousControlJSON() {
        let prefix = Data([15, 0, 0, 0, 0, 0, 0, 0, 1])
        for document in [#"{"lock":{"ignored":true}}"#, #"{"volume":{"percent":0,"percent":30}}"#,
                         #"{"lock":{},"status":{}}"#] {
            XCTAssertThrowsError(try SecureMessage(wire: prefix + Data(document.utf8)))
        }
    }

    func testIsolatedDiscoveryKeepsReleaseServiceStable() {
        XCTAssertEqual(RemoteService.serviceID(isolated: false), "CD7662C9-9F43-489F-BDD2-9E82E334D46B")
        XCTAssertEqual(RemoteService.serviceID(isolated: true), "7B97917D-AC8A-4C97-972E-F86859DF714E")
    }

    func testShortcutControlsUseExistingEncryptedRequestFormat() throws {
        let fields = MacDetail.allCases.map { MacAction.detail(field: $0) }
        let join = MacAction.joinAndConfirm(ssid: "Forget", password: nil)
        for action in fields + [.toggleWiFi, join, .joinAndConfirm(ssid: "Guest", password: "test")] {
            XCTAssertTrue(action.permitted(for: .phone))
            XCTAssertTrue(action.permitted(for: .automation))
            if case .joinAndConfirm = action {
                XCTAssertFalse(action.permitted(for: .watch))
            } else {
                XCTAssertTrue(action.permitted(for: .watch))
            }
            let message = SecureMessage.request(id: 7, action: action)
            let wire = try message.encoded()
            XCTAssertEqual(wire.first, 15)
            XCTAssertEqual(try SecureMessage(wire: wire), message)
        }
        let legacy = try SecureMessage.request(id: 7, action: .wifi(enabled: false)).encoded()
        XCTAssertEqual(String(decoding: legacy.dropFirst(9), as: UTF8.self), #"{"wifi":{"enabled":false}}"#)
        for invalid in [MacAction.joinAndConfirm(ssid: "", password: nil),
                        .joinAndConfirm(ssid: "Home", password: String(repeating: "x", count: 257))] {
            XCTAssertThrowsError(try SecureMessage.request(id: 7, action: invalid).encoded())
            XCTAssertThrowsError(try SecureMessage(wire: SecureMessage.encodePayload(15, invalid, id: 7)))
        }
    }

    func testProfileAwareScanIsOptIn() throws {
        var result = MacResult()
        result.networks = [NearbyNetwork(ssid: "Home", rssi: -51, security: "WPA2")]
        XCTAssertFalse(result.json.contains("known"))
        result.networks = [NearbyNetwork(ssid: "Home", rssi: -51, security: "WPA2", known: true)]
        let message = SecureMessage.result(id: 2, value: result)
        XCTAssertEqual(try SecureMessage(wire: message.encoded()), message)
        XCTAssertFalse(result.json.contains("password"))
    }

    func testSavedHotspotMetadataIsOptInAndLegacyScanBytesAreUnchanged() throws {
        let old = try SecureMessage.request(id: 1, action: .scanWiFi).encoded()
        XCTAssertEqual(String(decoding: old.dropFirst(9), as: UTF8.self), #"{"scanWiFi":{}}"#)
        var result = MacResult()
        result.networks = [NearbyNetwork(ssid: "Phone", rssi: -51, security: "WPA2", known: true)]
        XCTAssertFalse(result.json.contains("personalHotspot"))
        result.networks = [NearbyNetwork(ssid: "Phone", rssi: -51, security: "WPA2", known: true, personalHotspot: true)]
        let message = SecureMessage.result(id: 7, value: result)
        XCTAssertEqual(try SecureMessage(wire: message.encoded()), message)
        XCTAssertTrue(result.json.contains(#""personalHotspot":true"#))
    }

    func testHotspotRequestsAreBoundedAndOnlyAvailableOnTheForegroundPhone() throws {
        for action: MacAction in [.scanWiFi, .scanWiFiProfiles, .joinHotspot(name: "小明的 iPhone")] {
            XCTAssertTrue(action.permitted(for: .phone))
            XCTAssertFalse(action.permitted(for: .automation))
            XCTAssertFalse(action.permitted(for: .watch))
            let message = SecureMessage.request(id: 5, action: action)
            XCTAssertEqual(try SecureMessage(wire: message.encoded()), message)
        }
        for name in ["", "  ", "a\nb", String(repeating: "a", count: 129)] {
            XCTAssertThrowsError(try MacAction.joinHotspot(name: name).validate())
        }
        var result = MacResult()
        XCTAssertEqual(result.json, #"{"status":"completed"}"#)
        result.hotspots = ["iPhone", "iPad"]
        let response = SecureMessage.result(id: 5, value: result)
        XCTAssertEqual(try SecureMessage(wire: response.encoded()), response)
    }

    func testDetailsArePhoneOnlyAndDoNotChangeOldResults() throws {
        let action = MacAction.networkDetails(ssid: "Home")
        XCTAssertTrue(action.permitted(for: .phone))
        XCTAssertFalse(action.permitted(for: .watch))
        XCTAssertFalse(action.permitted(for: .automation))
        var result = MacResult()
        XCTAssertEqual(result.json, #"{"status":"completed"}"#)
        var info = NetworkDetails(ssid: "Home", connected: true)
        info.channel = 36
        info.address = "192.0.2.4"
        result.networkDetails = info
        for message in [SecureMessage.request(id: 1, action: action), .result(id: 1, value: result)] {
            XCTAssertEqual(try SecureMessage(wire: message.encoded()), message)
        }
    }

    func testExtendedDetailsKeepOldEncodingAndScope() throws {
        let id = UUID()
        let artwork = MacAction.shortcutArtwork(ids: [id])
        for action in [artwork, .networkConfiguration(ssid: "Home")] {
            XCTAssertTrue(action.permitted(for: .phone))
            XCTAssertFalse(action.permitted(for: .automation))
            XCTAssertFalse(action.permitted(for: .watch))
        }
        for scope: DeviceScope in [.phone, .automation, .watch] {
            XCTAssertTrue(MacAction.deviceStatus.permitted(for: scope))
        }
        var result = MacResult()
        result.networkDetails = NetworkDetails(ssid: "Home", connected: true)
        XCTAssertEqual(result.json, #"{"networkDetails":{"connected":true,"ssid":"Home"},"status":"completed"}"#)
        result.networkDetails?.ipv6 = ["2001:db8::1"]
        result.networkDetails?.dnsManual = false
        result.screen = ScreenStatus(locked: true, displayOn: true)
        for message: SecureMessage in [.request(id: 1, action: .deviceStatus), .request(id: 2, action: artwork),
                                       .request(id: 3, action: .networkConfiguration(ssid: "Home")),
                                       .result(id: 3, value: result)] {
            XCTAssertEqual(try SecureMessage(wire: message.encoded()), message)
        }
        for action: MacAction in [.networkConfiguration(ssid: ""), .shortcutArtwork(ids: []),
                                  .shortcutArtwork(ids: [id, id]), .shortcutArtwork(ids: (0..<5).map { _ in UUID() })] {
            XCTAssertThrowsError(try SecureMessage.request(id: 1, action: action).encoded())
        }
    }

    func testArtworkBatchFitsAndRejectsInvalidMasks() throws {
        let mask = Data(repeating: 0b00011011, count: 400)
        var result = MacResult()
        result.artwork = try (0..<4).map { _ in
            try XCTUnwrap(ShortcutArtwork(id: UUID(), rgb: 0xffffff, mask: mask))
        }
        XCTAssertEqual(result.artwork?.first?.alpha.prefix(4), Data([0, 85, 170, 255]))
        XCTAssertLessThanOrEqual(result.json.utf8.count, 3000)
        let message = SecureMessage.result(id: 1, value: result)
        XCTAssertEqual(try SecureMessage(wire: message.encoded()), message)
        let invalid = result.json.replacingOccurrences(of: mask.base64EncodedString(), with: "AA==")
        XCTAssertThrowsError(try JSONDecoder().decode(MacResult.self, from: Data(invalid.utf8)))
        XCTAssertNil(ShortcutArtwork(id: UUID(), rgb: 0x1000000, mask: mask))
    }

    func testExternalPowerIsIndependentOfCharging() {
        for state: MacSnapshot.Power in [.charging, .full, .pluggedIn, .desktop] {
            XCTAssertTrue(state.onExternalPower)
        }
        for state: MacSnapshot.Power in [.unknown, .battery] {
            XCTAssertFalse(state.onExternalPower)
        }
    }

    func testSiriIsPhoneOnlyAndSingleLine() throws {
        for action: MacAction in [.openSiri, .askSiri(text: "明天天气怎么样？"), .askSiri(text: String(repeating: "a", count: 1024))] {
            XCTAssertTrue(action.permitted(for: .phone))
            XCTAssertFalse(action.permitted(for: .watch))
            XCTAssertFalse(action.permitted(for: .automation))
            let message = SecureMessage.request(id: 9, action: action)
            XCTAssertEqual(try SecureMessage(wire: message.encoded()), message)
        }
        for input in ["", "   ", "a\nb", "a\0b", String(repeating: "你", count: 342)] {
            XCTAssertThrowsError(try SecureMessage.request(id: 9, action: .askSiri(text: input)).encoded())
        }
    }

    func testManualUnlockAndScreenReadAllowPairedDevicesOnly() throws {
        for action: MacAction in [.displayControls, .unlock] {
            XCTAssertTrue(action.permitted(for: .phone))
            XCTAssertTrue(action.permitted(for: .watch))
            XCTAssertFalse(action.permitted(for: .automation))
            let message = SecureMessage.request(id: 1, action: action)
            XCTAssertEqual(try SecureMessage(wire: message.encoded()), message)
        }
        let unlock = try SecureMessage.request(id: 1, action: .unlock).encoded()
        XCTAssertEqual(String(decoding: unlock.dropFirst(9), as: UTF8.self), #"{"unlock":{}}"#)
    }

    func testInteractiveControlsRequireForegroundPhoneAndBoundedValues() throws {
        let ids = [UUID(), UUID()]
        for action: MacAction in [.brightness(percent: 0), .brightness(percent: 100),
                                  .artworkChanges(ids: ids, known: [Data(), Data(repeating: 1, count: 12)])] {
            XCTAssertTrue(action.permitted(for: .phone))
            XCTAssertFalse(action.permitted(for: .automation))
            XCTAssertFalse(action.permitted(for: .watch))
            let message = SecureMessage.request(id: 1, action: action)
            XCTAssertEqual(try SecureMessage(wire: message.encoded()), message)
        }
        for action: MacAction in [.brightness(percent: -1), .brightness(percent: 101),
                                  .artworkChanges(ids: ids, known: []),
                                  .artworkChanges(ids: ids, known: [Data(), Data([1])]),
                                  .artworkChanges(ids: [ids[0], ids[0]], known: [Data(), Data()])] {
            XCTAssertThrowsError(try SecureMessage.request(id: 1, action: action).encoded())
        }
    }

    func testCapabilities() {
        let preset = NetworkPreset(name: "Home", ssid: "Home")
        for action: MacAction in [.save(preset: preset, password: nil, create: false),
                                  .delete(id: preset.id, revision: preset.revision)] {
            XCTAssertTrue(action.permitted(for: .phone))
            XCTAssertFalse(action.permitted(for: .automation))
            XCTAssertFalse(action.permitted(for: .watch))
        }
        for action: MacAction in [.scan, .scanKnown, .joinAutomatic(ssid: "Guest"), .join(ssid: "Home", password: nil), .run(id: UUID(), input: "hello")] {
            XCTAssertTrue(action.permitted(for: .automation))
            XCTAssertFalse(action.permitted(for: .watch))
        }
        for action: MacAction in [.lock, .wifi(enabled: false), .status, .actions, .presets, .knownNetworks,
                                  .joinKnown(ssid: "Home"), .actionPage(after: UUID()),
                                  .connect(id: preset.id), .run(id: UUID(), input: nil)] {
            XCTAssertTrue(action.permitted(for: .watch))
        }
    }
}
