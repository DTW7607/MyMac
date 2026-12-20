import AppKit
import SwiftUI

struct StatusMenu: View {
    @Bindable var model: ServerViewModel

    var body: some View {
        Text(model.statusText)
        if model.isEnabled {
            if model.status == .unauthorized {
                Button("Set Up Bluetooth Access…") { model.openSettings(.permissions) }
            } else if model.status == .advertising && !model.permissions.accessibility {
                Button("Set Up Keyboard and Trackpad…") { model.openSettings(.permissions) }
            }
        }
        Toggle("Allow Remote Control", isOn: $model.isEnabled)
            .keyboardShortcut("e")

        if model.isEnabled && !model.pendingDevices.isEmpty {
            Divider()
            Text("Waiting for approval")
            ForEach(model.pendingDevices) { device in
                if let scope = device.scope, let code = device.code {
                    Text(scope == .watch ? String(localized: "Watch · system controls and all Mac shortcuts") : String(localized: "Phone · input, Wi-Fi and all Mac shortcuts when locked"))
                    Text("Can also unlock this Mac when Remote Unlock is enabled.")
                    Text("Compare code: \(code)")
                }
                Button("Allow \(device.name) (\(device.shortID))") {
                    model.approve(device)
                }
                .disabled(!model.canApproveDevices)
            }
        }

        Divider()
        if model.trustResetError != nil {
            Button("Pairing Reset Failed…") { model.showTrustResetError() }
            Button("Forget All Devices…", role: .destructive) { model.forgetAllDevices() }
                .disabled(model.isResettingTrust)
        }
        Button("Settings…") { model.openSettings() }
            .keyboardShortcut(",")
        Button("About MyMac") { model.showAbout() }
        Divider()
        Button("Quit MyMac") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}
