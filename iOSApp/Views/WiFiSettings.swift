import RemoteClientCore
import RemoteProtocol
import SwiftUI

struct WiFiSettings: View {
    @Environment(\.scenePhase) private var phase
    let model: RemoteViewModel
    private let remote = SystemController.shared
    @State private var nearby: [NearbyNetwork] = []
    @State private var scanning = false
    @State private var truncated = false
    @State private var message: String?
    @State private var editor: Editor?
    @State private var detail: Detail?
    @State private var help = false
    @State private var changingPower: Bool?
    @State private var joining: Data?
    @State private var pending: Task<Void, Never>?

    private struct Editor: Identifiable {
        let id = UUID()
        let ssid: String?
    }

    private struct Detail: Hashable {
        let ssid: String
    }

    private var enabled: Bool { remote.cache?.state.wifi == true }
    private var networks: WiFiNetworks {
        WiFiNetworks(current: enabled ? remote.cache?.state.ssid : nil, nearby: nearby)
    }

    var body: some View {
        let list = networks
        List {
            Section {
                introduction
                Toggle("Wi-Fi", isOn: Binding(get: { changingPower ?? enabled }, set: setPower))
                    .padding(.leading, 28)
                    .disabled(!remote.connected || changingPower != nil || remote.cache?.state.wifi == nil)
                if let ssid = list.current {
                    networkRow(ssid, scan: list.details(for: ssid), current: true)
                }
            }
            if !remote.connected {
                Section {
                    Text(model.statusText)
                    Button("Reconnect") { remote.reconnect() }
                }
            } else if let message {
                Text(message).foregroundStyle(.secondary)
            }
            if enabled && remote.connected {
                if !list.known.isEmpty {
                    Section("Known Networks") {
                        ForEach(list.known, id: \.ssid.utf8Bytes) { scan in
                            networkRow(scan.ssid, scan: scan)
                        }
                    }
                }
                Section {
                    ForEach(list.others, id: \.ssid.utf8Bytes) { scan in
                        networkRow(scan.ssid, scan: scan)
                    }
                    Button("Other…") { editor = Editor(ssid: nil) }
                        .padding(.leading, 28)
                } header: {
                    HStack(spacing: 9) {
                        Text("Other Networks")
                        if scanning { ProgressView().controlSize(.small) }
                    }
                } footer: {
                    if truncated { Text("Showing strongest networks. Enter a name to join another.") }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $detail) { networkInfo($0) }
        .onChange(of: editor?.id) { _, value in
            if value != nil { cancelPendingJoin() }
        }
        .sheet(item: $editor) { item in
            NetworkEditor(network: item.ssid, perform: join)
        }
        .alert("Wi-Fi", isPresented: $help) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Tap a network to join on your Mac. Saved networks use macOS credentials. You’ll be asked for a password only when needed.")
        }
        .task(id: remote.connected && phase == .active) {
            guard phase == .active else { return }
            guard remote.connected else {
                nearby = []
                message = nil
                cancelPendingJoin()
                editor = nil
                detail = nil
                return
            }
            while remote.controlsBusy && remote.connected {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            guard remote.connected, !Task.isCancelled else { return }
            while !Task.isCancelled, remote.connected, phase == .active {
                if enabled, editor == nil, detail == nil, !help { await scan() }
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
            }
        }
        .onDisappear {
            if detail == nil { cancelPendingJoin() }
        }
        .onChange(of: enabled) { _, isOn in
            if !isOn {
                cancelPendingJoin()
                nearby = []
                truncated = false
            } else if changingPower == nil && remote.connected {
                Task { await scan() }
            }
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 5) {
            SettingsIcon(symbol: "wifi", color: .blue, size: 60)
                .padding(.bottom, 10)
            Text("Wi-Fi").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text("Connect your Mac to Wi-Fi and discover nearby networks and hotspots. [Learn more…](lazyremote:about-wifi)")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { url in
                    guard url.absoluteString == "lazyremote:about-wifi" else { return .discarded }
                    help = true
                    return .handled
                })
        }
        .listRowInsets(EdgeInsets(top: 15, leading: 20, bottom: 14, trailing: 20))
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    private func networkRow(_ ssid: String, scan: NearbyNetwork?, current: Bool = false) -> some View {
        let info = Detail(ssid: ssid)
        let waiting = joining == ssid.utf8Bytes
        return HStack(spacing: 10) {
            Button {
                if current { detail = info }
                else { connect(ssid, scan: scan) }
            } label: {
                HStack(spacing: 10) {
                    Group {
                        if waiting { ProgressView().controlSize(.small) }
                        else if current { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint) }
                        else { Color.clear }
                    }.frame(width: 18, height: 20).accessibilityHidden(true)
                    Text(verbatim: ssid).foregroundStyle(.primary).privacySensitive()
                    Spacer(minLength: 0)
                    if let scan {
                        if scan.security != "open" {
                            Image(systemName: "lock.fill").font(.footnote).accessibilityLabel("Secured network")
                        }
                        Image(systemName: "wifi", variableValue: scan.rssi >= -60 ? 1 : scan.rssi >= -75 ? 0.66 : 0.33)
                            .font(.body.weight(.medium))
                            .accessibilityLabel("\(scan.rssi) dBm")
                    }
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(current ? .isSelected : [])
            .disabled(waiting)
            .accessibilityValue(waiting ? Text("Joining…") : Text(""))
            Button { detail = info } label: {
                Image(systemName: "info.circle").font(.title2)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .padding(.horizontal, -8)
            .buttonStyle(.borderless)
            .accessibilityLabel("Network details for \(ssid)")
        }
        .frame(minHeight: current ? 58 : 56)
        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
        .alignmentGuide(.listRowSeparatorLeading) { _ in 28 }
    }

    private func networkInfo(_ info: Detail) -> some View {
        let list = networks
        let scan = list.details(for: info.ssid)
        let current = list.current?.utf8.elementsEqual(info.ssid.utf8) == true
        return NetworkInfo(ssid: info.ssid, current: current, scan: scan,
                           joining: joining == info.ssid.utf8Bytes, message: message,
                           join: { connect(info.ssid, scan: scan) },
                           enterPassword: { editor = Editor(ssid: info.ssid) })
    }

    private func cancelPendingJoin() {
        pending?.cancel()
        pending = nil
        joining = nil
    }

    private func join(_ action: MacAction) async -> MacResult {
        cancelPendingJoin()
        message = nil
        let result = await remote.requestFromUI(action)
        if result.status == .completed {
            detail = nil
            Task { await scan() }
        }
        return result
    }

    private func connect(_ ssid: String, scan: NearbyNetwork?) {
        guard remote.connected, joining != ssid.utf8Bytes else { return }
        let action: MacAction
        if let scan {
            guard let request = WiFiNetworks.joinAction(for: scan) else {
                editor = Editor(ssid: ssid)
                return
            }
            action = request
        } else {
            action = .joinAutomatic(ssid: ssid)
        }
        pending?.cancel()
        message = nil
        joining = ssid.utf8Bytes
        pending = Task {
            let result = await remote.requestFromUI(action)
            guard !Task.isCancelled else { return }
            joining = nil
            if result.status == .completed {
                if detail?.ssid.utf8Bytes == ssid.utf8Bytes { detail = nil }
                await self.scan()
            } else if result == .passwordRequired && scan == nil && editor == nil {
                editor = Editor(ssid: ssid)
            } else {
                // An older server may incorrectly report a password error on timeout.
                message = localizedMessage(result == .passwordRequired
                    ? "Could not confirm the connected network." : result.summary)
            }
        }
    }

    private func setPower(_ on: Bool) {
        guard remote.connected, changingPower == nil else { return }
        cancelPendingJoin()
        changingPower = on
        Task {
            let result = await remote.requestFromUI(.wifi(enabled: on))
            changingPower = nil
            message = result.reason.map(localizedMessage)
            if on && result.status == .completed && enabled { await scan() }
        }
    }

    private func scan() async {
        guard remote.connected, !remote.controlsBusy, enabled, changingPower == nil,
              joining == nil, !scanning, !Task.isCancelled else { return }
        scanning = true
        defer { scanning = false }
        let result = await remote.request(.scanKnown)
        guard remote.connected, enabled, !Task.isCancelled else { return }
        guard let found = result.networks else {
            if joining == nil { message = result.reason.map(localizedMessage) }
            return
        }
        nearby = found
        truncated = result.truncated == true
    }
}

private extension String {
    var utf8Bytes: Data { Data(utf8) }
}
