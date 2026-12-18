import AppKit
import Foundation
import RemoteProtocol
import RemoteServerCore
import SwiftUI

@MainActor
@Observable
final class ServerViewModel {
    private(set) var status: RemoteServer.Status = .stopped
    private(set) var devices: [PairedDevice] = []
    let permissions = PermissionCenter()
    @ObservationIgnored private var settingsWindow: NSWindow?
    var settingsTab: ControlSettings.Tab = .general
    var canAuthorize: Bool { approvedDevices.contains { $0.scope != nil } }

    func openSettings(_ tab: ControlSettings.Tab? = nil) {
        if let tab, settingsWindow?.attachedSheet == nil { settingsTab = tab }
        permissions.refresh()
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: ControlSettings(model: self)))
            window.title = String(localized: "MyMac Settings")
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("LazyRemoteSettings")
            window.center()
            settingsWindow = window
        }
        guard let window = settingsWindow else { return }
        NSApp.activate()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    private(set) var isResettingTrust = false
    private(set) var trustResetError: String?

    private static let enabledKey = "serverEnabled"

    private let server = RemoteServer()
    var control: MacControl { server.system }
    private var enabled: Bool
    private var launchAtLogin = LaunchAtLogin.isEnabled
    private var activity: NSObjectProtocol?

    var isEnabled: Bool {
        get { enabled }
        set {
            guard newValue != enabled else { return }
            enabled = newValue
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            if newValue { start() } else { stop() }
        }
    }

    var launchesAtLogin: Bool {
        get { launchAtLogin }
        set {
            LaunchAtLogin.set(newValue)
            launchAtLogin = LaunchAtLogin.isEnabled
        }
    }

    var canLaunchAtLogin: Bool { LaunchAtLogin.isAvailable }
    var canApproveDevices: Bool { !isResettingTrust && trustResetError == nil }

    var statusText: String {
        switch status {
        case .stopped: String(localized: "Off")
        case .advertising: clientText
        case .poweredOff: String(localized: "Bluetooth is off")
        case .unauthorized: String(localized: "Bluetooth access denied")
        case .unsupported: String(localized: "Bluetooth LE not supported")
        case .failed(let message): String(localized: "Error: \(localizedMessage(message))")
        }
    }

    var pendingDevices: [PairedDevice] { devices.filter { !$0.isApproved } }

    var approvedDevices: [PairedDevice] { devices.filter(\.isApproved) }

    private var connectedCount: Int {
        devices.filter { $0.isApproved && $0.isConnected }.count
    }

    private var clientText: String {
        switch connectedCount {
        case 0 where devices.isEmpty && trustResetError == nil:
            String(localized: "Open MyMac on your iPhone or Apple Watch to pair.")
        case 0: String(localized: "No devices connected")
        case 1: String(localized: "1 device connected")
        default: String(localized: "\(connectedCount) devices connected")
        }
    }

    var icon: Image {
        if trustResetError != nil || status == .unauthorized || (status == .advertising && !permissions.accessibility) {
            return Image(systemName: "exclamationmark.triangle.fill")
        }
        if case .failed = status { return Image(systemName: "exclamationmark.triangle.fill") }
        return Image(connectedCount > 0 ? "RemoteIconFill" : "RemoteIcon")
    }

    init() {
        UserDefaults.standard.register(defaults: [Self.enabledKey: true])
        enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)

        server.onSlider = { channel, percent in SystemHUD.show(channel, percent: percent) }
        server.onStatus = { [weak self] status in
            // RemoteServer always reports on the main queue.
            MainActor.assumeIsolated { self?.status = status }
        }
        server.onDevices = { [weak self] devices in
            MainActor.assumeIsolated { self?.devices = devices }
        }
        server.onTrustReset = { [weak self] result in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isResettingTrust = false
                switch result {
                case .succeeded: self.trustResetError = nil
                case .failed(let message): self.trustResetError = message
                }
            }
        }

        observeSystemEvents()

        if enabled && !permissions.controlReady && !UserDefaults.standard.bool(forKey: "permissionGuideShown") {
            DispatchQueue.main.async { [weak self] in
                self?.openSettings(.permissions)
                UserDefaults.standard.set(true, forKey: "permissionGuideShown")
            }
        }
        if enabled {
            start()
        }
    }

    func approve(_ device: PairedDevice) {
        guard canApproveDevices else { return }
        server.approve(device.id)
    }

    func forget(_ device: PairedDevice) {
        server.forget(device.id)
    }

    func forgetAllDevices() {
        guard !isResettingTrust else { return }
        isResettingTrust = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "Forget all devices?")
            alert.informativeText = String(localized: "All saved phone and watch approvals will be removed and connected devices will lose access. Reconnect each device and select Allow on this Mac to pair again. Your Mac identity and app settings will be kept.")
            alert.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\r"
            let forgetButton = alert.addButton(withTitle: String(localized: "Forget All Devices"))
            forgetButton.keyEquivalent = ""
            forgetButton.hasDestructiveAction = true
            NSApplication.shared.activate()
            guard alert.runModal() == .alertSecondButtonReturn else {
                self.isResettingTrust = false
                return
            }
            self.server.forgetAll()
        }
    }

    func showTrustResetError() {
        guard let trustResetError else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Pairing reset failed")
        alert.informativeText = localizedMessage(trustResetError)
        alert.addButton(withTitle: String(localized: "OK"))
        NSApplication.shared.activate()
        alert.runModal()
    }

    func showAbout() {
        NSApplication.shared.activate()
        NSApplication.shared.orderFrontStandardAboutPanel(nil)
    }

    private func start() {
        // Keep the listener responsive; App Nap would otherwise stall it.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Listening for the remote"
        )
        server.start()
    }

    private func stop() {
        server.stop()
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }

    private func observeSystemEvents() {
        for (event, active) in [("com.apple.screensaver.didstart", true), ("com.apple.screensaver.didstop", false)] {
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(event), object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.control.screenSaverChanged(active: active) }
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.permissions.refresh() }
        }
        // Sleep tears the listener down, so rebuild it rather than reporting a dead port.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.enabled else { return }
                self.refreshAccessibility()
                self.server.stop()
                self.server.start()
            }
        }

        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                // The notification lands before the new grant takes effect.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    self?.refreshAccessibility()
                }
            }
        }
    }

    private func refreshAccessibility() {
        permissions.refresh()
    }
}
