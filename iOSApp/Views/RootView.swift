import RemoteClientCore
import RemoteProtocol
import SwiftUI

enum SettingsItem: String, Hashable, Identifiable {
    case device = "Mac", wifi = "Wi-Fi", volume = "Volume", battery = "Battery"
    case lock = "Lock Screen", trackpad = "Trackpad", remote = "Remote"
    case keyboard = "Keyboard", spotlight = "Spotlight", actions = "Shortcuts"
    case language = "Language"

    var id: Self { self }
    var title: String { NSLocalizedString(rawValue, comment: "Settings row") }
    var artwork: (String, Color) {
        switch self {
        case .device: ("desktopcomputer", .gray)
        case .wifi: ("wifi", .blue)
        case .volume: ("speaker.wave.2.fill", .pink)
        case .battery: ("battery.100percent", .green)
        case .lock: ("lock.fill", .indigo)
        case .trackpad: ("rectangle.and.hand.point.up.left.fill", .blue)
        case .remote: ("appletvremote.gen4.fill", .black)
        case .keyboard: ("keyboard.fill", .gray)
        case .spotlight: ("magnifyingglass", .purple)
        case .actions: ("square.stack.3d.up.fill", .indigo)
        case .language: ("globe", .blue)
        }
    }
}

struct RootView: View {
    let model: RemoteViewModel
    private let remote = SystemController.shared
    @State private var path: [SettingsItem] = []
    @State private var spotlight = false
    @State private var query = ""
    @State private var notice: String?
    @State private var confirmLock = false
    @State private var locking = false
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 28
    @Environment(\.dynamicTypeSize) private var typeSize

    private var name: String {
        if case .connected(let current) = remote.status { return current }
        return remote.cache?.name ?? "Mac"
    }

    private var groups: [[SettingsItem]] {
        let groups: [[SettingsItem]] = [
            [.device], [.volume], [.wifi, .battery, .lock],
            [.trackpad, .remote, .keyboard, .spotlight], [.actions, .language]
        ]
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return groups }
        return groups.map { group in
            group.filter { item in
                [item.title, item.rawValue, detail(item), item == .device ? name : ""]
                    .contains { $0.localizedStandardContains(text) }
            }
        }.filter { !$0.isEmpty }
    }

    var body: some View {
        let separatorInset: CGFloat = min(tile, 42) + 14
        NavigationStack(path: $path) {
            List {
                if case .awaitingApproval = remote.status {
                    Section {
                        PairingInstructions(code: remote.code)
                    }
                }
                ForEach(groups, id: \.self) { group in
                    Section {
                        ForEach(group) { item in
                            if item == .volume {
                                volumeSlider
                            } else {
                                row(item)
                                    .frame(minHeight: 29)
                                    .listRowInsets(EdgeInsets(top: 11.5, leading: 18, bottom: 11.5, trailing: 20))
                                    .alignmentGuide(.listRowSeparatorLeading) { _ in return separatorInset }
                            }
                        }
                    } header: {
                        if group.first == .volume { Text("Volume") }
                    } footer: {
                        if group.first == .volume && remote.connected {
                            if let error = remote.volumeError {
                                Text(error)
                            } else if let snapshot = remote.cache, snapshot.state.volume == nil {
                                Text("This audio output has no adjustable volume.")
                            }
                        }
                        if group.first == .device && !remote.connected {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(model.statusText)
                                if let date = remote.cache?.time {
                                    Text("Last updated \(date, style: .relative) ago")
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .overlay { if groups.isEmpty { ContentUnavailableView.search(text: query) } }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search")
            .navigationDestination(for: SettingsItem.self) { item in
                switch item {
                case .trackpad, .remote, .keyboard:
                    InputSurface(tool: item, model: model) { path.append($0) }
                case .device: DeviceSettings(model: model)
                case .wifi: WiFiSettings(model: model)
                case .language: LanguageSettings()
                case .actions: ShortcutGrid(model: model)
                case .battery: BatteryPanel(model: model)
                case .lock, .spotlight, .volume: EmptyView()
                }
            }
            .blur(radius: spotlight ? 14 : 0)
            .fullScreenCover(isPresented: $spotlight) {
                SpotlightOverlay(model: model) { closeMac in
                    guard spotlight else { return }
                    spotlight = false
                    if closeMac { model.tap(.spotlight, feedback: false) }
                }
                .presentationBackground(.clear)
                .ignoresSafeArea(.keyboard)
            }
            .alert("Lock Screen", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Button("OK") { notice = nil }
            } message: { Text(notice ?? "") }
        }
    }

    @ViewBuilder private func row(_ item: SettingsItem) -> some View {
        switch item {
        case .lock:
            Button { confirmLock = true } label: {
                label(item).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!remote.connected || locking)
            .confirmationDialog("Lock this Mac?", isPresented: $confirmLock, titleVisibility: .visible) {
                Button("Lock Screen") {
                    Task {
                        guard remote.connected, !locking else { return }
                        locking = true
                        defer { locking = false }
                        let response = await remote.requestFromUI(.lock)
                        if response.status != .sent { notice = localizedMessage(response.summary) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
        case .trackpad, .remote, .keyboard:
            NavigationLink(value: item) { label(item) }
                .disabled(!remote.connected)
        case .spotlight:
            Button {
                model.tap(.spotlight)
                spotlight = true
            } label: {
                HStack {
                    label(item)
                    Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundStyle(.tertiary)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!remote.connected)
        default:
            NavigationLink(value: item) { label(item) }
        }
    }

    private var volumeSlider: some View {
        HStack(spacing: 0) {
            Button { model.tap(.volumeDown) } label: {
                Image(systemName: "speaker.fill")
                    .frame(width: 44, height: 52).contentShape(Rectangle())
            }
            .accessibilityLabel("Volume down")
            .disabled(remote.adjustingVolume)
            Slider(value: Binding(get: { Double(remote.volumeLevel) }, set: remote.adjustVolume),
                   in: 0...100) { Text("Volume") }
                .accessibilityValue("\(remote.volumeLevel)%")
                .tint(.accentColor)
                .padding(.leading, 1)
                .padding(.trailing, 2.33)
            Button { model.tap(.volumeUp) } label: {
                Image(systemName: "speaker.wave.3.fill")
                    .frame(width: 45, height: 52).contentShape(Rectangle())
            }
            .accessibilityLabel("Volume up")
            .disabled(remote.adjustingVolume)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color(uiColor: .secondaryLabel))
        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 11.33))
        .disabled(!remote.connected || remote.cache?.state.volume == nil)
    }

    private func label(_ item: SettingsItem) -> some View {
        let (symbol, color) = item.artwork
        let dimension = min(tile, 42)
        let value = detail(item)
        return HStack(spacing: 14) {
            SettingsIcon(symbol: symbol, color: color, size: dimension)
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Text(item == .device ? name : item.title).foregroundStyle(.primary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2).layoutPriority(1)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if !value.isEmpty {
                    Text(value).foregroundStyle(.secondary).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        .privacySensitive(item == .wifi)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private func detail(_ item: SettingsItem) -> String {
        let cache = remote.cache
        switch item {
        case .device: return remote.connected ? String(localized: "Connected") : String(localized: "Offline")
        case .wifi: return cache?.wifi ?? "—"
        case .volume: return cache?.sound ?? "—"
        case .battery: return cache?.battery ?? "—"
        case .language: return Locale.current.localizedString(forIdentifier: Bundle.main.preferredLocalizations.first ?? "en") ?? ""
        default: return ""
        }
    }
}

private struct PairingInstructions: View {
    let code: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Pair with Mac", systemImage: "checkmark.shield.fill").font(.headline)
            Text(code ?? "—").font(.title2.monospaced()).privacySensitive()
            Text("Compare this code on your Mac. Select Allow only if both codes match.")
            Text("Paired devices can run all current and future shortcuts on this Mac, even when the iPhone is locked.")
                .font(.subheadline).foregroundStyle(.secondary)
        }.padding(.vertical, 5)
    }
}

private struct DeviceSettings: View {
    let model: RemoteViewModel
    private let remote = SystemController.shared
    @State private var forget = false

    var body: some View {
        Form {
            Section {
                if case .awaitingApproval = remote.status { PairingInstructions(code: remote.code) }
                LabeledContent("Bluetooth", value: model.statusText)
                if let time = remote.cache?.time { LabeledContent("Last updated") { Text(time, style: .time) } }
                Button("Reconnect") { model.reconnect() }.disabled(remote.busy)
                if case .unauthorized = remote.status {
                    Button("Open Settings") { openSettings() }
                }
            }
            Section {
                Button("Forget Mac", role: .destructive) { forget = true }
                    .confirmationDialog("Forget this Mac?", isPresented: $forget, titleVisibility: .visible) {
                        Button("Forget Mac", role: .destructive) { model.forgetMac() }
                    } message: {
                        Text("Remove this phone on the Mac before pairing again. Saved automations will lose access.")
                    }
            }
        }.navigationTitle("Mac")
    }
}

@MainActor
private func openSettings() {
    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
    UIApplication.shared.open(url)
}

private struct LanguageSettings: View {
    var body: some View {
        Form {
            Section {
                ForEach(Bundle.main.localizations.filter { $0 != "Base" }.sorted(), id: \.self) { id in
                    HStack {
                        Text(Locale(identifier: id).localizedString(forIdentifier: id) ?? id)
                        Spacer()
                        if id == Bundle.main.preferredLocalizations.first {
                            Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("Selected")
                        }
                    }
                }
            } footer: {
                Text("Choose the app language in iPhone Settings. If Language is missing, add another language in Settings → General → Language & Region.")
            }
            Button("Open Settings") { openSettings() }
        }.navigationTitle("Language")
    }
}
