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
    private var window: NSWindow?
    private(set) var accessibility = KeyInjector.isTrusted
    private(set) var bluetooth = CBManager.authorization
    private(set) var locationStatus: CLAuthorizationStatus = .notDetermined
    private(set) var locationEnabled = true
    var wifiReady: Bool {
        locationEnabled && locationStatus == .authorizedAlways
    }
    var ready: Bool { accessibility && wifiReady && bluetooth == .allowedAlways }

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

    func show() {
        refresh()
        if window == nil {
            let panel = NSWindow(contentViewController: NSHostingController(rootView: PermissionGuide(center: self)))
            panel.title = String(localized: "Permissions")
            panel.styleMask = [.titled, .closable, .miniaturizable]
            panel.isReleasedWhenClosed = false
            panel.center()
            window = panel
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func requestLocation() {
        if window?.isVisible != true { show() }
        if locationEnabled && location.authorizationStatus == .notDetermined {
            window?.makeKeyAndOrderFront(nil)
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

private struct PermissionGuide: View {
    let center: PermissionCenter
    @Environment(\.controlActiveState) private var activity

    var body: some View {
        Form {
            Section {
                Text("Grant access to this copy of LazyRemote in System Settings → Privacy & Security. Check the app path if more than one copy is installed.")
                HStack {
                    Text(Bundle.main.bundlePath).font(.caption).foregroundStyle(.secondary)
                        .textSelection(.enabled).lineLimit(2).truncationMode(.middle)
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                }
            }
            Section {
                row("Bluetooth", "antenna.radiowaves.left.and.right",
                    "Connect a nearby iPhone or Apple Watch. Turn Bluetooth on and enable LazyRemote under Bluetooth.",
                    center.bluetooth == .allowedAlways, restricted: center.bluetooth == .restricted) {
                    center.open("Privacy_Bluetooth")
                }
                row("Accessibility", "accessibility",
                    "Required for Lock Screen, keyboard, trackpad, media keys, the system volume indicator and Spotlight. Enable this app under Accessibility. Use + to add it if missing.",
                    center.accessibility) {
                    if !center.accessibility { KeyInjector.requestTrust() }
                    center.open("Privacy_Accessibility")
                }
                row("Wi-Fi & Location", "location.fill",
                    "Allow Location Services for network names, scanning and joining Wi-Fi. Turn on Location Services for this Mac and this app.",
                    center.wifiReady, restricted: center.locationStatus == .restricted,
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
            HStack {
                Button("Check Again") { center.refresh() }
                Spacer()
                Text("If access is still missing, quit and reopen this app.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 586, height: 664)
        .onChange(of: activity, initial: true) { _, state in if state != .inactive { center.refresh() } }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if NSApp.isActive && !Task.isCancelled { center.refresh() }
            }
        }
    }

    private func row(_ title: LocalizedStringKey, _ icon: String, _ detail: LocalizedStringKey,
                     _ granted: Bool?, restricted: Bool = false, request: Bool = false,
                     open: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(.tint).font(.title2).frame(width: 25)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(title).font(.headline)
                    if granted == true { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    else if granted == nil { Text("As needed").foregroundStyle(.secondary) }
                    else if restricted { Text("Restricted").foregroundStyle(.orange) }
                    else { Text("Not enabled").foregroundStyle(.orange) }
                }
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(action: open) {
                if request { Text("Request Access") } else { Text("Open Settings") }
            }
        }
        .padding(.vertical, 4)
    }
}
