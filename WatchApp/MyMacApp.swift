import RemoteProtocol
import RemoteClientCore
import SwiftUI

@main
struct MyMacApp: App {
    @Environment(\.scenePhase) private var phase
    private let remote = SystemController.shared

    var body: some Scene {
        WindowGroup {
            WatchPanel(remote: remote)
                .onChange(of: phase, initial: true) { _, value in
                    if value == .active { remote.active(true) }
                    else if value == .background { remote.active(false) }
                }
        }
    }
}

struct WatchPanel: View {
    @Environment(\.scenePhase) private var phase
    let remote: SystemController
    @State private var forgetting = false
    @State private var screenControl = ScreenControl()

    var body: some View {
        NavigationStack {
            List {
                if let cache = remote.cache {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(cache.name).font(.headline)
                        Label(cache.wifi, systemImage: "wifi").lineLimit(1)
                        HStack {
                            Label(remote.adjustingVolume ? "\(remote.volumeLevel)%" : cache.sound, systemImage: "speaker.wave.2")
                            Label(cache.battery, systemImage: cache.powerIcon)
                        }
                        Text(cache.time, style: .time).foregroundStyle(.secondary)
                    }.font(.caption)
                }
                if let message = remote.message {
                    Text(message).font(.caption)
                }
                if remote.connected {
                    Section("Control") {
                        Button("Lock Mac", systemImage: "lock") { remote.perform(.lock) }
                            .disabled(remote.adjustingVolume)
                        Button {
                            remote.message = nil
                            screenControl.changeLock(unlock: true)
                        } label: {
                            if screenControl.showProgress { ProgressView() }
                            else { Label("Unlock Screen", systemImage: "lock.open") }
                        }
                        .disabled(remote.adjustingVolume)
                        if remote.cache?.state.volume != nil {
                            Slider(value: Binding(get: { Double(remote.volumeLevel) }, set: remote.adjustVolume),
                                   in: 0...100, step: 5) { Text("Volume") }
                        }
                        Toggle("Wi-Fi", isOn: Binding(get: { remote.cache?.state.wifi == true },
                                                      set: { remote.perform(.wifi(enabled: $0)) }))
                            .disabled(remote.adjustingVolume)
                    }
                    if remote.cache?.state.wifi == true {
                        NavigationLink("Known Networks") {
                            WatchChoices(remote: remote, networks: true)
                        }
                    }
                    NavigationLink("Actions") {
                        WatchChoices(remote: remote, networks: false)
                    }
                } else {
                    switch remote.status {
                    case .awaitingApproval:
                        Text("Match this code on your Mac").font(.caption)
                        Text(remote.code ?? "—").monospaced()
                    case .failed(let reason): Text(localizedMessage(reason))
                    case .poweredOff: Text("Turn on Bluetooth")
                    case .unauthorized: Text("Allow Bluetooth")
                    default: Text("Connecting…")
                    }
                }
                Button("Reconnect") { remote.reconnect() }.disabled(remote.adjustingVolume)
                Button("Forget Mac", role: .destructive) { forgetting = true }.disabled(remote.adjustingVolume)
            }
            .navigationTitle("MyMac")
            .task(id: remote.connected && phase == .active) {
                if remote.connected && phase == .active { _ = await remote.requestFromUI(.deviceStatus) }
            }
            .disabled(screenControl.busy || (remote.busy && !remote.adjustingVolume))
            .modifier(ScreenControlEvents(control: screenControl))
            .confirmationDialog("Forget Mac?", isPresented: $forgetting) {
                Button("Forget Mac", role: .destructive) { remote.client.forgetMac() }
            }
        }
    }
}

private struct WatchChoices: View {
    let remote: SystemController
    let networks: Bool
    @State private var known: [NearbyNetwork] = []

    var body: some View {
        List {
            if remote.busy { ProgressView() }
            if let message = remote.message { Text(message).font(.caption) }
            if networks {
                ForEach(known, id: \.ssid) { item in
                    Button(item.ssid) { remote.perform(.joinKnown(ssid: item.ssid)) }
                }
                if !remote.busy && known.isEmpty { Text("No known networks nearby.") }
            } else {
                ForEach(remote.actions) { item in
                    Button(item.name) { remote.perform(.run(id: item.id, input: nil)) }
                }
                if !remote.busy && remote.actions.isEmpty { Text("No shortcuts found.") }
            }
        }
        .disabled(!remote.connected || remote.controlsBusy)
        .navigationTitle(networks ? String(localized: "Known Networks") : String(localized: "Actions"))
        .task(id: remote.connected) {
            remote.message = nil
            known = []
            guard remote.connected else { return }
            let result = await remote.request(networks ? .knownNetworks : .actions)
            known = result.networks ?? []
            remote.message = result.reason.map(localizedMessage)
        }
    }
}
