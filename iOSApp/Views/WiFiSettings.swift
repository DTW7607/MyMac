import RemoteClientCore
import RemoteProtocol
import SwiftUI

struct WiFiSettings: View {
    @Environment(\.scenePhase) private var phase
    let model: RemoteViewModel
    private let remote = SystemController.shared
    @State private var results = WiFiScan()
    @State private var scanID: UUID?
    @State private var message: String?
    @State private var editor: Editor?
    @State private var detail: Detail?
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
        WiFiNetworks(current: enabled ? remote.cache?.state.ssid : nil, nearby: results.nearby, hotspots: results.hotspots)
    }

    var body: some View {
        let list = networks
        List {
            Section {
                Toggle(isOn: Binding(get: { changingPower ?? enabled }, set: setPower)) {
                    HStack(spacing: 12) {
                        SettingsIcon(symbol: "wifi", color: .blue, size: 30)
                        Text("Enable on Mac")
                    }
                }
                .frame(minHeight: 56)
                .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 20))
                .disabled(!remote.connected || changingPower != nil || joining != nil || remote.cache?.state.wifi == nil)
                if let ssid = list.current {
                    networkRow(ssid, scan: list.details(for: ssid), current: true)
                }
            } footer: {
                if remote.connected && remote.cache?.state.wifi == false && changingPower == nil {
                    Text("Wi-Fi is off on your Mac. You can still control it over Bluetooth.")
                }
            }
            if !remote.connected {
                Section {
                    Text(model.statusText)
                    Button("Reconnect") { remote.reconnect() }
                }
            } else if let message = message ?? results.warning(current: list.current).map(localizedMessage) {
                Text(message).foregroundStyle(.secondary)
            }
            if enabled && remote.connected {
                if !list.hotspots.isEmpty || !list.savedHotspots.isEmpty {
                    Section("Personal Hotspots") {
                        ForEach(list.hotspots, id: \.utf8Bytes) { name in
                            networkRow(name, scan: nil, hotspot: true)
                        }
                        ForEach(list.savedHotspots, id: \.ssid.utf8Bytes) { scan in
                            networkRow(scan.ssid, scan: scan)
                        }
                    }
                }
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
                        .disabled(joining != nil)
                } header: {
                    HStack(spacing: 9) {
                        Text("Other Networks")
                        if scanID != nil { ProgressView().controlSize(.small) }
                    }
                } footer: {
                    if results.truncated { Text("Showing strongest networks. Enter a name to join another.") }
                }
            }
        }
        .listStyle(.insetGrouped)
        .macWiFiTitle(Text("Wi-Fi"))
        .navigationDestination(item: $detail) { networkInfo($0) }
        .onChange(of: editor?.id) { _, value in
            if value != nil { cancelPendingJoin() }
        }
        .sheet(item: $editor) { item in
            NetworkEditor(network: item.ssid, perform: join)
        }
        .refreshable { await scan() }
        .task(id: [remote.connected, phase == .active, enabled, changingPower == nil]) {
            guard phase == .active else { return }
            guard remote.connected else {
                results = WiFiScan()
                scanID = nil
                message = nil
                cancelPendingJoin()
                editor = nil
                detail = nil
                return
            }
            guard enabled, changingPower == nil else { return }
            while remote.controlsBusy && remote.connected {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            guard remote.connected, !Task.isCancelled else { return }
            while !Task.isCancelled, remote.connected, phase == .active {
                if editor == nil, detail == nil { await scan() }
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
            }
        }
        .onDisappear {
            if detail == nil { cancelPendingJoin() }
        }
        .onChange(of: enabled) { _, isOn in
            if !isOn {
                cancelPendingJoin()
                scanID = nil
                results = WiFiScan()
            }
        }
    }

    private func networkRow(_ ssid: String, scan: NearbyNetwork?, current: Bool = false, hotspot: Bool = false) -> some View {
        let info = Detail(ssid: ssid)
        let waiting = joining == ssid.utf8Bytes
        return HStack(spacing: 10) {
            Button {
                if current { detail = info }
                else { connect(ssid, scan: scan, hotspot: hotspot) }
            } label: {
                HStack(spacing: 10) {
                    Group {
                        if waiting { ProgressView().controlSize(.small) }
                        else if current { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint) }
                        else if hotspot || scan?.personalHotspot == true { Image(systemName: "personalhotspot").foregroundStyle(.tint) }
                        else { Color.clear }
                    }.frame(width: 18, height: 20).accessibilityHidden(true)
                    Text(verbatim: ssid).foregroundStyle(.primary).privateInBackground()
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
            .disabled(joining != nil || changingPower != nil)
            .accessibilityValue(waiting ? Text("Joining…") : Text(""))
            if !hotspot {
                Button { detail = info } label: {
                    Image(systemName: "info.circle").font(.title2)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .padding(.horizontal, -8)
                .buttonStyle(.borderless)
                .disabled(joining != nil)
                .accessibilityLabel("Network details for \(ssid)")
            }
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
        if result.status == .completed || result.status == .sent {
            detail = nil
        }
        return result
    }

    private func connect(_ ssid: String, scan: NearbyNetwork?, hotspot: Bool = false) {
        guard remote.connected, joining == nil, changingPower == nil else { return }
        let action: MacAction
        if hotspot {
            action = .joinHotspot(name: ssid)
        } else if let scan {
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
            if result.status == .completed || result.status == .sent {
                if detail?.ssid.utf8Bytes == ssid.utf8Bytes { detail = nil }
            } else if result == .passwordRequired && !hotspot && scan == nil && editor == nil {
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
        scanID = nil
        results = WiFiScan()
        message = nil
        changingPower = on
        let session = remote.session
        Task {
            let result = await remote.requestFromUI(.wifi(enabled: on))
            changingPower = nil
            guard session == remote.session, remote.connected else { return }
            message = result.reason.map(localizedMessage)
        }
    }

    private func scan() async {
        guard remote.connected, !remote.controlsBusy, enabled, changingPower == nil,
              joining == nil, scanID == nil, !Task.isCancelled else { return }
        let id = UUID()
        scanID = id
        defer { if scanID == id { scanID = nil } }
        let result = await remote.request(.scanWiFiProfiles)
        guard scanID == id, remote.connected, enabled, !Task.isCancelled else { return }
        results.update(result)
    }
}

private extension String {
    var utf8Bytes: Data { Data(utf8) }
}

extension SystemController {
    var macDisplayName: String {
        if case .connected(let current) = status { return current }
        return cache?.name ?? "Mac"
    }
}

extension View {
    @MainActor func macWiFiTitle(_ title: Text) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        title.font(.headline).accessibilityAddTraits(.isHeader)
                        HStack(spacing: 4) {
                            Image(systemName: "laptopcomputer").accessibilityHidden(true)
                            Text(verbatim: SystemController.shared.macDisplayName)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .dynamicTypeSize(...DynamicTypeSize.large)
                    .privateInBackground()
                    .accessibilityElement(children: .combine)
                }
            }
    }
}
