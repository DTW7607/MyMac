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

    func testHotspotsIncludeSleepingPhonesAndDoNotRepeatConnectedOrBroadcastNames() {
        let list = WiFiNetworks(current: "Current", nearby: [scan("Visible"), scan("WiFi")],
                                hotspots: ["Visible", "Current", "Sleeping", "Sleeping"])
        XCTAssertEqual(list.hotspots, ["Visible", "Sleeping"])
        XCTAssertEqual(list.others.map(\.ssid), ["WiFi"])
        XCTAssertTrue(list.known.isEmpty)
    }

    func testScanNegotiatesOnlyAdvertisedFeatures() {
        XCTAssertEqual(WiFiNetworks.scanAction(includeProfiles: true, instant: true, known: true), .scanWiFiProfiles)
        XCTAssertEqual(WiFiNetworks.scanAction(includeProfiles: false, instant: true, known: true), .scanWiFi)
        XCTAssertEqual(WiFiNetworks.scanAction(includeProfiles: true, instant: false, known: true), .scanKnown)
        XCTAssertEqual(WiFiNetworks.scanAction(includeProfiles: true, instant: false, known: false), .scan)
    }

    func testVisibleSavedHotspotKeepsKnownJoinAndInstantDiscoveryTakesPriority() {
        let phone = NearbyNetwork(ssid: "Phone", rssi: -50, security: "WPA2", known: true, personalHotspot: true)
        let other = NearbyNetwork(ssid: "iPhone 17", rssi: -61, security: "WPA2", known: true)
        let open = NearbyNetwork(ssid: "Campus", rssi: -40, security: "open", known: true, personalHotspot: true)
        let list = WiFiNetworks(current: nil, nearby: [phone, phone, other, open])
        XCTAssertEqual(list.savedHotspots, [phone])
        XCTAssertEqual(list.known, [other, open])
        XCTAssertTrue(list.hotspots.isEmpty)
        XCTAssertEqual(WiFiNetworks.joinAction(for: phone), .joinKnown(ssid: "Phone"))
        let instant = WiFiNetworks(current: nil, nearby: [phone], hotspots: ["Phone"])
        XCTAssertEqual(instant.hotspots, ["Phone"])
        XCTAssertTrue(instant.savedHotspots.isEmpty)
        XCTAssertTrue(instant.known.isEmpty)
        let current = WiFiNetworks(current: "Phone", nearby: [phone], hotspots: ["Phone"])
        XCTAssertTrue(current.hotspots.isEmpty && current.savedHotspots.isEmpty && current.known.isEmpty)
    }

    func testRadioStartupWarningClearsOnConnectionAndSuccessfulRescan() {
        var state = WiFiScan()
        var partial = MacResult(.completed, "Turn on Wi-Fi and allow Location on the Mac.")
        partial.hotspots = ["Phone"]
        partial.networks = []
        state.update(partial)
        XCTAssertEqual(state.warning(current: nil), partial.reason)
        XCTAssertEqual(state.hotspots, ["Phone"])
        XCTAssertNil(state.warning(current: "Home"))

        var complete = MacResult()
        complete.networks = [scan("Home")]
        state.update(complete)
        XCTAssertNil(state.warning(current: nil))
        XCTAssertEqual(state.nearby.map(\.ssid), ["Home"])
        XCTAssertTrue(state.hotspots.isEmpty)
    }

    func testFailedScanPreservesListAndEmptySuccessClearsWarning() {
        var state = WiFiScan()
        var complete = MacResult()
        complete.networks = [scan("Home")]
        state.update(complete)
        state.update(.unauthorized)
        XCTAssertEqual(state.warning(current: "Home"), MacResult.unauthorized.reason)
        XCTAssertEqual(state.nearby.count, 1)
        complete.networks = []
        state.update(complete)
        XCTAssertNil(state.warning(current: nil))
        XCTAssertTrue(state.nearby.isEmpty)
    }

    func testSSIDBytesRemainDistinct() {
        let list = WiFiNetworks(current: "é", nearby: [scan("é"), scan("e\u{301}")])
        XCTAssertEqual(list.others.count, 1)
        XCTAssertEqual(list.others.first?.ssid.utf8.count, 3)
    }
}
