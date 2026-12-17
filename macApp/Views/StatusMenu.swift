import AppKit
import SwiftUI

struct StatusMenu: View {
    @Bindable var model: ServerViewModel

    var body: some View {
        Button("Open LazyRemote Settings…", systemImage: "gearshape") { model.openSettings() }
            .keyboardShortcut(",")
        Button("Authorize Script…", systemImage: "terminal") { model.openSettings(authorize: true) }
            .disabled(!model.canAuthorize)
        Button("Permissions…", systemImage: "hand.raised") { model.permissions.show() }
        if !model.permissions.ready { Text("Review Mac permissions") }
        Divider()
        Text(model.statusText)
        if model.isEnabled {
            Text(model.clientText)
        }

        Divider()

        Toggle("Enabled", isOn: $model.isEnabled)
            .keyboardShortcut("e")

        if model.isEnabled {
            if !model.pendingDevices.isEmpty {
                Divider()
                Text("Waiting for approval")
                ForEach(model.pendingDevices) { device in
                    if let scope = device.scope, let code = device.code {
                        Text(scope == .watch ? String(localized: "Watch · system controls and all Mac shortcuts") : String(localized: "Phone · input, Wi-Fi and all Mac shortcuts when locked"))
                        Text("Compare code: \(code)")
                    }
                    Button("Allow \(device.name) (\(device.shortID))") {
                        model.approve(device)
                    }
                    .disabled(!model.canApproveDevices)
                }
            }

            if !model.approvedDevices.isEmpty {
                Divider()
                Menu("Paired Devices") {
                    ForEach(model.approvedDevices) { device in
                        Button(device.isConnected ? String(localized: "Remove \(device.name) (connected)") : String(localized: "Remove \(device.name)")) {
                            model.forget(device)
                        }
                    }
                }
            }
        }

        Divider()

        Button("Forget All Devices…", role: .destructive) {
            model.forgetAllDevices()
        }
        .disabled(model.isResettingTrust)

        if model.trustResetError != nil {
            Button("Pairing Reset Failed…") {
                model.showTrustResetError()
            }
        }

        Divider()

        Toggle("Launch at Login", isOn: $model.launchesAtLogin)
            .disabled(!model.canLaunchAtLogin)

        Divider()

        Button("About LazyRemote") {
            model.showAbout()
        }
        Button("Quit LazyRemote") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
