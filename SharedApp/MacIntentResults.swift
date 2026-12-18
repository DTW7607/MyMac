import AppIntents
import Foundation
import RemoteProtocol

// Keep transport details private. Shortcuts receives values from this request
// only, never a cached snapshot when the Mac did not reply.
private extension MacResult {
    var succeeded: Bool { status == .completed || status == .sent }
    var statusText: String { localizedMessage(status.rawValue.capitalized) }
    var failure: String? { succeeded ? nil : reason ?? statusText }
}

struct MacStatusValue: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Mac Status"

    @Property(title: "Volume") var volume: Int?
    @Property(title: "Battery Level") var battery: Int?
    @Property(title: "Wi-Fi Name") var wifiName: String?
    @Property(title: "Wi-Fi Enabled") var wifiEnabled: Bool?
    @Property(title: "Power Source") var power: String?
    @Property(title: "Screen Locked") var locked: Bool?
    @Property(title: "Display On") var displayOn: Bool?
    @Property(title: "Success") var success: Bool
    @Property(title: "Status") var status: String
    @Property(title: "Error Message") var error: String?

    init() {}

    init(_ result: MacResult) {
        self.init()
        volume = result.snapshot?.volume
        battery = result.snapshot?.battery
        wifiName = result.snapshot?.ssid
        wifiEnabled = result.snapshot?.wifi
        locked = result.screen?.locked
        displayOn = result.screen?.displayOn
        power = result.snapshot.map { localizedMessage($0.power.rawValue) }
        success = result.succeeded
        status = result.statusText
        error = result.failure
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "Mac Status", subtitle: "\(error ?? status)")
    }
}

struct MacVolumeValue: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Volume Result"
    @Property(title: "Volume") var volume: Int?
    @Property(title: "Success") var success: Bool
    @Property(title: "Status") var status: String
    @Property(title: "Error Message") var error: String?

    init() {}

    init(_ result: MacResult) {
        self.init()
        volume = result.snapshot?.volume
        success = result.succeeded
        status = result.statusText
        error = result.failure
    }

    var displayRepresentation: DisplayRepresentation {
        if let volume { return DisplayRepresentation(title: "Volume \(volume)%") }
        return DisplayRepresentation(title: "\(error ?? status)")
    }
}

struct MacWiFiValue: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Wi-Fi Result"
    @Property(title: "Wi-Fi Name") var wifiName: String?
    @Property(title: "Wi-Fi Enabled") var wifiEnabled: Bool?
    @Property(title: "Success") var success: Bool
    @Property(title: "Status") var status: String
    @Property(title: "Error Message") var error: String?

    init() {}

    init(_ result: MacResult) {
        self.init()
        wifiName = result.snapshot?.ssid
        wifiEnabled = result.snapshot?.wifi
        success = result.succeeded
        status = result.statusText
        error = result.failure
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(error ?? wifiName ?? status)")
    }
}

struct MacActionValue: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Action Result"
    @Property(title: "Output") var output: String?
    @Property(title: "Success") var success: Bool
    @Property(title: "Status") var status: String
    @Property(title: "Error Message") var error: String?
    @Property(title: "Message") var message: String?

    init() {}

    init(_ result: MacResult) {
        self.init()
        output = result.output
        success = result.succeeded
        status = result.statusText
        error = result.failure
        message = result.reason
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(message ?? status)")
    }
}

#if os(iOS)
struct MacNetworkValue: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Wi-Fi Network"
    @Property(title: "Wi-Fi Name") var wifiName: String
    @Property(title: "Signal Strength") var signal: Int
    @Property(title: "Security") var security: String
    @Property(title: "Known Network") var known: Bool

    init() {}

    init(_ network: NearbyNetwork) {
        self.init()
        wifiName = network.ssid
        signal = network.rssi
        security = localizedMessage(network.security)
        known = network.known == true
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(wifiName)", subtitle: "\(signal) dBm")
    }
}

struct MacScanValue: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Nearby Networks"
    @Property(title: "Network Names") var names: [String]
    @Property(title: "Wi-Fi Networks") var networks: [MacNetworkValue]
    @Property(title: "Partial List") var truncated: Bool
    @Property(title: "Success") var success: Bool
    @Property(title: "Status") var status: String
    @Property(title: "Error Message") var error: String?

    init() {}

    init(_ result: MacResult) {
        self.init()
        names = result.networks?.map(\.ssid) ?? []
        networks = result.networks?.map(MacNetworkValue.init) ?? []
        truncated = result.truncated == true
        success = result.succeeded
        status = result.statusText
        error = result.failure
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "Nearby Networks", subtitle: "\(error ?? status)")
    }
}
#endif
