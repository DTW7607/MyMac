import RemoteProtocol
import SwiftUI

struct NetworkInfo: View {
    let ssid: String
    let current: Bool
    let scan: NearbyNetwork?
    let joining: Bool
    let message: String?
    let join: () -> Void
    let enterPassword: () -> Void
    private let remote = SystemController.shared
    @State private var details: NetworkDetails?
    @State private var loading = false
    @State private var error: String?

    private var active: Bool { remote.connected && remote.cache?.state.wifi == true }
    private var info: NetworkDetails? {
        guard active, details?.connected == current else { return nil }
        return details
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Network name", value: ssid).privacySensitive()
                if current && active {
                    Label("Connected", systemImage: "checkmark").foregroundStyle(.tint)
                } else if scan?.known == true {
                    Label("Known Network", systemImage: "checkmark.circle")
                }
                if let security = info?.security ?? scan?.security {
                    LabeledContent("Security", value: localizedMessage(security))
                }
                if !current && active {
                    Button(action: join) {
                        HStack {
                            Text("Join Network or Hotspot")
                            if joining { Spacer(); ProgressView() }
                        }
                    }.disabled(joining)
                    if let scan, scan.known == true, scan.security != "open", scan.security != "Enterprise" {
                        Button("Enter Password…", action: enterPassword)
                    }
                }
            } footer: {
                if let message { Text(message) }
            }
            if active {
                Section {
                    if let rssi = info?.rssi ?? scan?.rssi {
                        LabeledContent("Signal Strength", value: "\(rssi) dBm")
                    }
                    if let band = info?.band { LabeledContent("Frequency Band", value: band) }
                    if let channel = info?.channel { LabeledContent("Channel", value: String(channel)) }
                    if let rate = info?.rateMbps { LabeledContent("Transmit Rate", value: "\(rate) Mbps") }
                    if loading { ProgressView().frame(maxWidth: .infinity) }
                } footer: {
                    if let error { Text(error) }
                }
            }
            if current, let info {
                if let address = info.address {
                    Section("IPv4 Address") {
                        LabeledContent("IP Address", value: address)
                        if let subnet = info.subnet { LabeledContent("Subnet Mask", value: subnet) }
                        if let router = info.router { LabeledContent("Router", value: router) }
                    }
                    .privacySensitive().textSelection(.enabled)
                }
                if let servers = info.dns, !servers.isEmpty {
                    Section("DNS") {
                        ForEach(servers.indices, id: \.self) { Text(verbatim: servers[$0]) }
                    }
                    .privacySensitive().textSelection(.enabled)
                }
            }
        }
        .navigationTitle(Text(verbatim: ssid))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: [active, current]) {
            details = nil
            error = nil
            loading = active
            guard active else { return }
            let result = await remote.requestFromUI(.networkDetails(ssid: ssid))
            guard !Task.isCancelled else { return }
            loading = false
            if let value = result.networkDetails, value.ssid.utf8.elementsEqual(ssid.utf8) {
                details = value
            } else {
                error = result.reason.map(localizedMessage)
            }
        }
    }
}
