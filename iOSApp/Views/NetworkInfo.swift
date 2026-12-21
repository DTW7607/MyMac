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
        List {
            if !active {
                Section { Text("Offline").foregroundStyle(.secondary) }
            } else {
                if !current {
                    Section {
                        Button(action: join) {
                            HStack {
                                Text("Join This Network on Mac")
                                if joining { Spacer(); ProgressView() }
                            }
                        }.disabled(joining)
                        if let scan, scan.known == true, scan.security != "open", scan.security != "Enterprise" {
                            Button("Enter Password…", action: enterPassword).disabled(joining)
                        }
                    } footer: {
                        if let message { Text(message) }
                    }
                } else {
                    Section {
                        LabeledContent("Mac Connection", value: String(localized: "Connected"))
                    }
                }
                if loading { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
                if let error { Text(error).foregroundStyle(.secondary) }
                if current, let info { configuration(info) }
                radio
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.defaultMinListRowHeight, 52)
        .macWiFiTitle(Text(verbatim: ssid))
        .task(id: [active, current]) {
            details = nil
            error = nil
            loading = active
            guard active else { return }
            let result = await remote.requestFromUI(.networkConfiguration(ssid: ssid))
            guard !Task.isCancelled else { return }
            loading = false
            if let value = result.networkDetails, value.ssid.utf8.elementsEqual(ssid.utf8) {
                details = value
            } else {
                error = result.reason.map(localizedMessage)
            }
        }
    }

    @ViewBuilder private func configuration(_ info: NetworkDetails) -> some View {
        if let constrained = info.lowDataMode {
            Section {
                LabeledContent("Low Data Mode", value: constrained ? String(localized: "On") : String(localized: "Off"))
            } footer: {
                Text("Low Data Mode reduces background network activity on your Mac.")
            }
        }
        if let address = info.wifiAddress {
            Section {
                LabeledContent("Wi-Fi Address", value: address)
                    .privateInBackground().textSelection(.enabled)
            } footer: {
                Text("Manage Auto-Join, private addresses and saved networks in Wi-Fi settings on your Mac.")
            }
        }
        if let type = info.wifiType {
            Section {
                LabeledContent("Wi-Fi Type") {
                    Text("Wi-Fi \(type)").multilineTextAlignment(.trailing)
                }
            }
        }
        if info.address != nil || info.ipv4Mode != nil {
            Section("IPv4 Address") {
                if let mode = info.ipv4Mode { LabeledContent("Configure IP", value: localizedMessage(mode)) }
                if let address = info.address { LabeledContent("IP Address", value: address) }
                if let subnet = info.subnet { LabeledContent("Subnet Mask", value: subnet) }
                if let router = info.router { LabeledContent("Router", value: router) }
            }
            .privateInBackground().textSelection(.enabled)
        }
        if info.ipv6?.isEmpty == false || info.ipv6Router != nil {
            Section("IPv6 Address") {
                if let addresses = info.ipv6, !addresses.isEmpty {
                    NavigationLink {
                        addressList(addresses).macWiFiTitle(Text("IPv6 Address"))
                    } label: {
                        LabeledContent("IP Address") {
                            if addresses.count == 1 { Text("1 address") }
                            else { Text("\(addresses.count) addresses") }
                        }
                    }
                }
                if let router = info.ipv6Router {
                    LabeledContent("Router", value: router).textSelection(.enabled)
                }
            }
            .privateInBackground()
        }
        if let servers = info.dns, !servers.isEmpty {
            Section("DNS") {
                NavigationLink {
                    addressList(servers).macWiFiTitle(Text("DNS"))
                } label: {
                    LabeledContent("Configure DNS") {
                        if let manual = info.dnsManual {
                            if manual { Text("Manual") } else { Text("Automatic") }
                        }
                    }
                }
            }
        }
        if let mode = info.proxyMode {
            Section("HTTP Proxy") {
                LabeledContent("Configure Proxy", value: localizedMessage(mode))
            }
        }
    }

    private func addressList(_ addresses: [String]) -> some View {
        List(addresses.indices, id: \.self) { index in
            Text(verbatim: addresses[index]).privateInBackground().textSelection(.enabled)
        }
    }

    private var radio: some View {
        Section {
            if !current && scan?.known == true { Label("Known Network", systemImage: "checkmark.circle") }
            if let security = info?.security ?? scan?.security {
                LabeledContent("Security", value: localizedMessage(security))
            }
            if let rssi = info?.rssi ?? scan?.rssi { LabeledContent("Signal Strength", value: "\(rssi) dBm") }
            if let band = info?.band { LabeledContent("Frequency Band", value: band) }
            if let channel = info?.channel { LabeledContent("Channel", value: String(channel)) }
            if let rate = info?.rateMbps { LabeledContent("Transmit Rate", value: "\(rate) Mbps") }
        } header: {
            if current && info != nil { Text("Connection Details") }
            else if !current && (info != nil || scan != nil) { Text("Network Information") }
        }
    }
}
