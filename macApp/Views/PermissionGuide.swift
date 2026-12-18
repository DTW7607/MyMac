import AppKit
import CoreBluetooth
import CoreLocation
import RemoteServerCore
import SwiftUI

@MainActor
@Observable
final class PermissionCenter: NSObject, CLLocationManagerDelegate {
    private let location = CLLocationManager()
    private(set) var locationMessage: String?
    private var prompt: Task<Void, Never>?
    private(set) var accessibility = KeyInjector.isTrusted
    private(set) var bluetooth = CBManager.authorization
    private(set) var locationStatus: CLAuthorizationStatus = .notDetermined
    private(set) var locationEnabled = true
    var wifiReady: Bool {
        locationEnabled && locationStatus == .authorizedAlways
    }
    var controlReady: Bool { accessibility && bluetooth == .allowedAlways }

    override init() {
        super.init()
        location.delegate = self
        refresh()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in self?.refresh() }
    }

    func refresh() {
        accessibility = KeyInjector.isTrusted
        bluetooth = CBManager.authorization
        locationStatus = location.authorizationStatus
        if locationStatus != .notDetermined {
            prompt?.cancel()
            locationMessage = locationStatus == .denied ? String(localized: "Location access was denied. Enable this app in Location Services.") : nil
        }
        Task {
            locationEnabled = await Task.detached { CLLocationManager.locationServicesEnabled() }.value
        }
    }

    func requestLocation() {
        if locationEnabled && location.authorizationStatus == .notDetermined {
            NSApp.activate()
            prompt?.cancel()
            locationMessage = String(localized: "Waiting for permission from macOS…")
            prompt = Task {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                location.requestWhenInUseAuthorization()
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                refresh()
                if locationStatus == .notDetermined {
                    locationMessage = String(localized: "No prompt? Check Location Services in System Settings, then try again.")
                }
            }
        } else {
            open("Privacy_LocationServices")
        }
    }

    func open(_ pane: String) {
        let prefix = "x-apple.systempreferences:com.apple.preference.security?"
        if let url = URL(string: prefix + pane), NSWorkspace.shared.open(url) { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }
}

struct PermissionGuide: View {
    let center: PermissionCenter
    @Environment(\.controlActiveState) private var activity

    var body: some View {
        Form {
            Section("Connect and Control") {
                row("Bluetooth", "antenna.radiowaves.left.and.right",
                    "Connect a nearby iPhone or Apple Watch.",
                    center.bluetooth == .allowedAlways, restricted: center.bluetooth == .restricted) {
                    center.open("Privacy_Bluetooth")
                }
                row("Accessibility", "accessibility",
                    "Use the keyboard, trackpad, media keys, screen lock and Spotlight.",
                    center.accessibility, hint: "Enable MyMac under Accessibility. Use + to add it if missing.") {
                    if !center.accessibility { KeyInjector.requestTrust() }
                    center.open("Privacy_Accessibility")
                }
            }
            Section("Optional Features") {
                row("Wi-Fi & Location", "location.fill",
                    "Allow location access to see network names and join Wi-Fi networks.",
                    center.wifiReady, optional: true, restricted: center.locationStatus == .restricted,
                    request: center.locationEnabled && center.locationStatus == .notDetermined) {
                    center.requestLocation()
                }
                if let note = center.locationMessage {
                    HStack {
                        Text(note).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Location Services") { center.open("Privacy_LocationServices") }
                    }
                }
                AutomationAccess(center: center)
            }
            DisclosureGroup("Troubleshooting") {
                Text("Grant access to this copy of MyMac in System Settings → Privacy & Security. Check the app path if more than one copy is installed.")
                HStack {
                    Text(Bundle.main.bundlePath).font(.caption).foregroundStyle(.secondary)
                        .textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                }
                HStack {
                    Button("Check Again") { center.refresh() }
                    Spacer()
                    Text("If access is still missing, quit and reopen this app.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: activity, initial: true) { _, state in if state != .inactive { center.refresh() } }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if NSApp.isActive && !Task.isCancelled { center.refresh() }
            }
        }
    }

    private func row(_ title: LocalizedStringKey, _ icon: String, _ detail: LocalizedStringKey,
                     _ granted: Bool, hint: LocalizedStringKey? = nil, optional: Bool = false,
                     restricted: Bool = false, request: Bool = false,
                     open: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(.tint).font(.title2).frame(width: 25)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(title).font(.headline)
                    if granted { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    else if restricted { Text("Restricted").foregroundStyle(.orange) }
                    else if optional { Text("As needed").foregroundStyle(.secondary) }
                    else { Text("Not enabled").foregroundStyle(.orange) }
                }
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !granted, let hint { Text(hint).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer()
            if !granted {
                Button(action: open) {
                    if request { Text("Request Access") } else { Text("System Settings…") }
                }
                .accessibilityHint(Text(title))
            }
        }
        .padding(.vertical, 4)
    }
}
