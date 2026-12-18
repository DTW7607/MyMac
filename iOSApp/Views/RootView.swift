import LocalAuthentication
import RemoteClientCore
import RemoteProtocol
import SwiftUI

enum SettingsItem: String, Hashable, Identifiable {
    case device = "Mac", wifi = "Wi-Fi", volume = "Volume"
    case brightness = "Brightness"
    case trackpad = "Trackpad", remote = "Remote"
    case keyboard = "Keyboard", spotlight = "Spotlight", actions = "Shortcuts"

    var id: Self { self }
    var title: String { NSLocalizedString(rawValue, comment: "Settings row") }
    var artwork: (String, Color) {
        switch self {
        case .device: ("desktopcomputer", .gray)
        case .wifi: ("wifi", .blue)
        case .volume: ("speaker.wave.2.fill", .pink)
        case .brightness: ("sun.max.fill", .orange)
        case .trackpad: ("rectangle.and.hand.point.up.left.fill", .blue)
        case .remote: ("appletvremote.gen4.fill", .black)
        case .keyboard: ("keyboard.fill", .gray)
        case .spotlight: ("magnifyingglass", .purple)
        case .actions: ("square.stack.3d.up.fill", .indigo)
        }
    }
}

struct RootView: View {
    let model: RemoteViewModel
    private let remote = SystemController.shared
    @State private var path: [SettingsItem] = []
    @State private var notice: String?
    @State private var overlay: SettingsItem?
    @State private var siri = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var screenTask: Task<Void, Never>?
    @State private var showScreenProgress = false
    @State private var authenticating = false
    @State private var lastUnlock: ContinuousClock.Instant?
    private var locking: Bool { screenTask != nil }
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 28
    @Environment(\.dynamicTypeSize) private var typeSize

    private var showsBrightness: Bool { remote.brightness != nil || remote.recovery.brightness != nil }

    private let groups: [[SettingsItem]] = [
        [.device], [.volume, .brightness], [.wifi],
        [.trackpad, .remote], [.actions]
    ]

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
                            } else if item == .brightness {
                                if showsBrightness { brightnessSlider }
                            } else {
                                row(item)
                                    .frame(minHeight: 29)
                                    .listRowInsets(EdgeInsets(top: 11.5, leading: 18, bottom: 11.5, trailing: 20))
                                    .alignmentGuide(.listRowSeparatorLeading) { _ in return separatorInset }
                            }
                        }
                    } footer: {
                        if group.contains(.brightness), showsBrightness, let error = remote.brightnessError {
                            Text(error)
                        }
                        if group.contains(.volume) && remote.connected {
                            if let error = remote.volumeError {
                                Text(error)
                            } else if let snapshot = remote.cache, snapshot.state.volume == nil {
                                Text("This audio output has no adjustable volume.")
                            }
                        }
                        if group.first == .device && !remote.connected && !remote.reconnecting {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(model.statusText)
                                if let date = remote.cache?.time {
                                    LastUpdate(date: date)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("MyMac")
            .navigationBarTitleDisplayMode(.inline)
            .onDisappear {
                screenTask?.cancel()
                remote.editVolume(false)
                remote.editBrightness(false)
            }
            .blur(radius: siri ? 8 : 0)
            .accessibilityHidden(siri)
            .overlay {
                if siri {
                    InputBackdrop()
                        .ignoresSafeArea(.container)
                        .contentShape(.rect)
                        .onTapGesture { siri = false }
                        .accessibilityHidden(true)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: siri)
            .modifier(SiriPanel(active: $siri, enabled: !locked && !locking))
            .toolbar {
                if #available(iOS 26.0, *) {
                    ToolbarItem(placement: .bottomBar) {
                        lockButton
                            .glassEffect(.regular.interactive(), in: Circle())
                            // Offset the toolbar's extra inset around a standalone item.
                            .padding(.horizontal, -5)
                    }
                    .sharedBackgroundVisibility(.hidden)
                    ToolbarSpacer(.fixed, placement: .bottomBar)
                    DefaultToolbarItem(kind: .search, placement: .bottomBar)
                } else {
                    ToolbarItem(placement: .bottomBar) {
                        lockButton.background(.regularMaterial, in: Circle())
                    }
                }
            }
            .navigationDestination(for: SettingsItem.self) { item in
                switch item {
                case .trackpad, .remote:
                    InputSurface(tool: item, model: model, open: openTool)
                case .device: DeviceSettings(model: model)
                case .wifi: WiFiSettings(model: model)
                case .actions: ShortcutGrid(model: model)
                case .keyboard, .spotlight, .brightness, .volume: EmptyView()
                }
            }
            .alert("Screen Control", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Button("OK") { notice = nil }
            } message: { Text(notice ?? "") }
        }
        .allowsHitTesting(overlay == nil)
        .accessibilityHidden(overlay != nil)
        .blur(radius: overlay != nil ? 8 : 0)
        .overlay {
            if overlay == .spotlight {
                SpotlightOverlay(model: model) { overlay = nil }
            } else if overlay == .keyboard {
                KeyboardSurface(model: model) { overlay = nil }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: overlay)
        .onChange(of: phase) {
            if phase == .background || (phase == .inactive && !authenticating) {
                screenTask?.cancel()
            }
        }
        .onChange(of: remote.session) {
            screenTask?.cancel()
            lastUnlock = nil
            overlay = nil
        }
        .task(id: siri && remote.connected && phase == .active ? remote.session : nil) {
            if siri && remote.connected && phase == .active && remote.recovery.mac != nil {
                await remote.refreshDisplay()
            }
        }
        .task(id: remote.connected && phase == .active ? remote.session : nil, priority: .utility) {
            if remote.connected && phase == .active { await remote.prepareShortcutsAtLaunch() }
        }
        .task(id: path.isEmpty && overlay == nil && !siri && remote.connected && phase == .active) {
            while path.isEmpty && overlay == nil && !siri && remote.connected && phase == .active && !Task.isCancelled {
                if !locking && !remote.controlsBusy { await remote.refreshDisplay() }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    private func openTool(_ item: SettingsItem) {
        guard overlay == nil, model.isConnected else { return }
        if item == .spotlight { model.tap(.spotlight) }
        overlay = item
    }

    private var locked: Bool { remote.screen?.locked == true }

    private var lockButton: some View {
        Button { changeLock(unlock: locked) } label: {
            ZStack {
                if showScreenProgress {
                    ProgressView()
                } else {
                    Image(systemName: locked ? "lock.fill" : "lock.open.fill")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 20, height: 20)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 48, height: 48)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(locked ? Text("Unlock Screen") : Text("Lock Screen"))
        .disabled(!remote.connected || locking || remote.screen?.locked == nil)
    }

    private func row(_ item: SettingsItem) -> some View {
        NavigationLink(value: item) { label(item) }
            .disabled(item != .device && !remote.connected)
    }

    private func changeLock(unlock: Bool) {
        guard remote.connected, !locking, remote.screen?.locked == unlock else { return }
        let session = remote.session
        screenTask = Task {
            defer { screenTask = nil }
            if unlock {
                guard remote.canUnlock else {
                    notice = String(localized: "Enable this iPhone under Remote Unlock in MyMac Settings on your Mac.")
                    return
                }
                authenticating = true
                defer { authenticating = false }
                do {
                    let reason = String(localized: "Unlock the paired Mac")
                    guard try await LAContext().evaluatePolicy(.deviceOwnerAuthentication,
                                                               localizedReason: reason) else { return }
                    // Face ID can finish before the scene becomes active again.
                    for _ in 0..<20 {
                        guard phase == .inactive, !Task.isCancelled else { break }
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                } catch {
                    if let failure = error as? LAError, [.userCancel, .systemCancel, .appCancel].contains(failure.code) { return }
                    notice = error.localizedDescription
                    return
                }
            }
            guard !Task.isCancelled, session == remote.session, remote.connected,
                  remote.screen?.locked == unlock else { return }
            let indicator = Task {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                guard !Task.isCancelled else { return }
                showScreenProgress = true
            }
            defer {
                indicator.cancel()
                showScreenProgress = false
            }

            let reply = unlock ? await requestUnlock(session: session) : await remote.requestFromUI(.lock)
            guard let result = reply, !Task.isCancelled, session == remote.session, remote.connected else { return }
            // Publish the confirmed state before removing the spinner in the same UI update.
            if unlock && result.status == .completed {
                remote.recordConfirmedUnlock()
                return
            }

            // Lock acknowledges dispatch only. Keep showing progress until the Mac
            // reports the change, without sending another lock command.
            let lockingMac = !unlock && result.status == .sent
            let deadline = ContinuousClock.now + .seconds(2)
            while true {
                await remote.refreshDisplay()
                guard !Task.isCancelled, session == remote.session, remote.connected else { return }
                guard lockingMac, remote.screen?.locked != true, ContinuousClock.now < deadline else { break }
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            }
            if !lockingMac && !(unlock && remote.screen?.locked == false) {
                notice = localizedMessage(result.summary)
            }
        }
    }

    private func requestUnlock(session: UUID) async -> MacResult? {
        await UnlockRetry.perform(
            lastConfirmed: lastUnlock,
            isCurrent: { session == remote.session && remote.connected && remote.canUnlock &&
                phase == .active && path.isEmpty && !siri },
            request: { action in
                let reply = await remote.requestFromUI(action)
                if action == .unlock, reply.status == .completed, session == remote.session {
                    lastUnlock = .now
                }
                return reply
            }
        )
    }

    private var brightnessSlider: some View {
        HStack(spacing: 0) {
            Button { model.tap(.brightnessDown) } label: {
                Image(systemName: "sun.min.fill").frame(width: 44, height: 46).contentShape(Rectangle())
            }.accessibilityLabel("Brightness down")
            Slider(value: Binding(get: { remote.recovery.brightness.map(Double.init) ?? remote.brightnessPosition },
                                  set: remote.adjustBrightness),
                   in: 0...100, onEditingChanged: remote.editBrightness) { Text("Brightness") }
                .accessibilityValue("\(remote.recovery.brightness ?? remote.brightnessLevel)%")
                .padding(.leading, 1)
                .padding(.trailing, 2.33)
            Button { model.tap(.brightnessUp) } label: {
                Image(systemName: "sun.max.fill").frame(width: 45, height: 46).contentShape(Rectangle())
            }.accessibilityLabel("Brightness up")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color(uiColor: .secondaryLabel))
        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 11.33))
        .disabled(!remote.connected || remote.brightness == nil)
    }

    private var volumeSlider: some View {
        HStack(spacing: 0) {
            Button { model.tap(.volumeDown) } label: {
                Image(systemName: "speaker.fill")
                    .frame(width: 44, height: 46).contentShape(Rectangle())
            }
            .accessibilityLabel("Volume down")
            .disabled(remote.adjustingVolume)
            Slider(value: Binding(get: { remote.volumePosition }, set: remote.adjustVolume),
                   in: 0...100, onEditingChanged: remote.editVolume) { Text("Volume") }
                .accessibilityValue("\(remote.volumeLevel)%")
                .tint(.accentColor)
                .padding(.leading, 1)
                .padding(.trailing, 2.33)
            Button { model.tap(.volumeUp) } label: {
                Image(systemName: "speaker.wave.3.fill")
                    .frame(width: 45, height: 46).contentShape(Rectangle())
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
            if item == .actions {
                Image("ShortcutsApp").resizable()
                    .frame(width: dimension, height: dimension)
                    .clipShape(RoundedRectangle(cornerRadius: dimension * 0.235, style: .continuous))
                    .accessibilityHidden(true)
            } else {
                SettingsIcon(symbol: symbol, color: color, size: dimension)
            }
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Text(item == .device ? remote.macDisplayName : item.title)
                    .foregroundStyle(.primary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2).layoutPriority(1)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if item == .device && remote.connected && remote.cache?.state.power.onExternalPower == true {
                    HStack(spacing: 1) {
                        Image(systemName: "bolt.fill").font(.caption.weight(.bold))
                            .accessibilityLabel("Connected to power")
                        Text(value)
                    }
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .accessibilityElement(children: .combine)
                } else if !value.isEmpty {
                    Text(value).foregroundStyle(.secondary).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        .privateInBackground(item == .wifi)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private func detail(_ item: SettingsItem) -> String {
        let cache = remote.cache
        switch item {
        case .device:
            if remote.reconnecting { return String(localized: "Reconnecting…") }
            return remote.connected ? (cache?.battery ?? "—") : String(localized: "Offline")
        case .wifi: return remote.connected || remote.reconnecting ? (cache?.wifi ?? "—") : ""
        case .volume: return cache?.sound ?? "—"
        case .brightness: return remote.brightness.map { "\($0)%" } ?? "—"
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
    @State private var screen: ScreenStatus?
    @State private var reconnecting = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Form {
            Section {
                if case .awaitingApproval = remote.status { PairingInstructions(code: remote.code) }
                LabeledContent("Bluetooth", value: model.statusText)
                if let time = remote.cache?.time {
                    LabeledContent("Last updated") { LastUpdate(date: time, showLabel: false) }
                }
                Button("Reconnect") {
                    reconnecting = true
                    model.reconnect()
                }
                .disabled(reconnecting)
                .task(id: reconnecting) {
                    guard reconnecting else { return }
                    try? await Task.sleep(for: .seconds(2))
                    reconnecting = false
                }
                if case .unauthorized = remote.status {
                    Button("Open Settings") { openSettings() }
                }
            }
            Section("Device Status") {
                LabeledContent("Battery", value: remote.cache?.battery ?? "—")
                LabeledContent("Power Source", value: localizedMessage(remote.cache?.state.power.rawValue ?? "unknown"))
                LabeledContent("Screen Lock", value: (remote.connected ? screen?.locked : nil).map {
                    $0 ? String(localized: "Locked") : String(localized: "Unlocked")
                } ?? "—")
                LabeledContent("Display", value: (remote.connected ? screen?.displayOn : nil).map {
                    $0 ? String(localized: "Awake") : String(localized: "Asleep")
                } ?? "—")
            }
            Section {
                Button("Forget Mac", role: .destructive) { forget = true }
                    .confirmationDialog("Forget this Mac?", isPresented: $forget, titleVisibility: .visible) {
                        Button("Forget Mac", role: .destructive) { model.forgetMac() }
                    } message: {
                        Text("Remove this phone on the Mac before pairing again. Saved automations will lose access.")
                    }
            }
        }
        .navigationTitle("Mac")
        .task(id: remote.connected && phase == .active) {
            screen = nil
            while remote.connected && phase == .active && !Task.isCancelled {
                let result = await remote.requestFromUI(.deviceStatus)
                guard !Task.isCancelled else { return }
                screen = result.screen
                guard result.screen != nil else { return }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }
}

@MainActor
private func openSettings() {
    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
    UIApplication.shared.open(url)
}

private struct LastUpdate: View {
    let date: Date
    var showLabel = true

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            let value = relative(to: context.date)
            if showLabel { Text("Last updated \(value)") }
            else { Text(verbatim: value) }
        }
    }

    private func relative(to now: Date) -> String {
        let elapsed = now.timeIntervalSince(date)
        guard elapsed >= 60 else { return String(localized: "Just now") }
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .numeric
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }
}
