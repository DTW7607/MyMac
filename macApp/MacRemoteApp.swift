import SwiftUI

@MainActor
private final class MenuDelegate: NSObject, NSApplicationDelegate {
    lazy var model = ServerViewModel()

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        model.openSettings()
        return false
    }
}

@main
struct MacRemoteApp: App {
    @NSApplicationDelegateAdaptor(MenuDelegate.self) private var delegate
    private var model: ServerViewModel { delegate.model }

    var body: some Scene {
        #if DEBUG && LAZY_DEVELOPMENT_PAIRING
        Window("LazyRemote Dev", id: "dev-pairing") {
            DevelopmentPairing(model: model)
        }
        .windowResizability(.contentSize)
        #endif
        MenuBarExtra {
            StatusMenu(model: model)
        } label: {
            #if DEBUG && LAZY_DEVELOPMENT_PAIRING
            Image(systemName: "macbook.and.iphone")
                .accessibilityLabel("LazyRemote Dev")
            #else
            model.icon
                .opacity(model.isEnabled ? 1 : 0.4)
            #endif
        }
        .menuBarExtraStyle(.menu)
    }
}

#if DEBUG && LAZY_DEVELOPMENT_PAIRING
/// Keep pairing accessible when macOS hides a second menu bar item.
private struct DevelopmentPairing: View {
    @Bindable var model: ServerViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(model.statusText, systemImage: "desktopcomputer")
                    .font(.headline)
                Spacer()
                Toggle("Enabled", isOn: $model.isEnabled).toggleStyle(.switch)
            }
            Text(model.clientText).foregroundStyle(.secondary)
            Divider()
            if model.pendingDevices.isEmpty && model.approvedDevices.isEmpty {
                Text("Open LazyRemote Dev on your iPhone or Apple Watch to pair.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(model.pendingDevices) { device in
                if let code = device.code, let scope = device.scope {
                    Text("Match this code on \(device.name) before allowing access.")
                    Text(code).font(.title.monospaced()).textSelection(.enabled)
                    Text(scope == .watch
                         ? String(localized: "Allows system controls and all current and future Mac shortcuts.")
                         : String(localized: "Allows input, Wi-Fi and all current and future Mac shortcuts, even when the phone is locked."))
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Allow \(device.name) (\(device.shortID))") {
                        model.approve(device)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canApproveDevices)
                }
            }
            ForEach(model.approvedDevices) { device in
                HStack {
                    Text(device.name)
                    Text(device.isConnected ? String(localized: "Connected") : String(localized: "Offline")).foregroundStyle(.secondary)
                    Spacer()
                    Button("Remove", role: .destructive) { model.forget(device) }
                }
            }
            Divider()
            HStack {
                Button("Permissions…") { model.permissions.show() }
                Button("Settings…") { model.openSettings() }
                Spacer()
                Button("Quit LazyRemote Dev") { NSApp.terminate(nil) }
            }
        }
        .padding(22)
        .frame(width: 418)
    }
}
#endif
