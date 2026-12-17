import RemoteClientCore
import RemoteProtocol
import XCTest

final class WiFiNetworksTests: XCTestCase {
    private func scan(_ ssid: String) -> NearbyNetwork {
        NearbyNetwork(ssid: ssid, rssi: -60, security: "WPA2")
    }

    func testMacProfilesAreKnownWithoutDuplicatingCurrentOrRepeatedSSIDs() {
        let known = ["Home", "Work", "Cafe"].map {
            NearbyNetwork(ssid: $0, rssi: -50, security: "WPA2", known: true)
        }
        let list = WiFiNetworks(current: "Home", nearby: known + known + [scan("Guest")])
        XCTAssertEqual(list.known, Array(known.dropFirst()))
        XCTAssertEqual(list.details(for: "Home"), known.first)
        XCTAssertEqual(list.others, [scan("Guest")])
    }

    func testPasswordEntryOnlyForUnknownPersonalNetwork() {
        for security in ["open", "WPA2", "WPA3", "Enterprise", "secured"] {
            let saved = NearbyNetwork(ssid: "Home", rssi: -55, security: security, known: true)
            XCTAssertEqual(WiFiNetworks.joinAction(for: saved), .joinKnown(ssid: "Home"))
        }
        XCTAssertNil(WiFiNetworks.joinAction(for: scan("Guest")))
        XCTAssertEqual(WiFiNetworks.joinAction(for: .init(ssid: "Cafe", rssi: -55, security: "open")),
                       .join(ssid: "Cafe", password: ""))
    }

    func testSSIDBytesRemainDistinct() {
        let list = WiFiNetworks(current: "é", nearby: [scan("é"), scan("e\u{301}")])
        XCTAssertEqual(list.others.count, 1)
        XCTAssertEqual(list.others.first?.ssid.utf8.count, 3)
    }
}
