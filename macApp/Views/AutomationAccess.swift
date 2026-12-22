import AppKit
import Carbon
import SwiftUI

/// macOS grants Automation individually for each target. Check consent
/// without actually sending an event or starting the selected app.
struct AutomationAccess: View {
    let center: PermissionCenter
    @State private var apps: [String: String] = [:]
    @State private var selection = ""
    @State private var checking = false
    @State private var status: OSStatus?
    @Environment(\.controlActiveState) private var activity

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "gearshape.2").foregroundStyle(.tint).font(.title2).frame(width: 25)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Automation").font(.headline)
                    if status == OSStatus(noErr) { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    else if status == OSStatus(errAEEventNotPermitted) { Text("Denied").foregroundStyle(.orange) }
                    else { Text("As needed").foregroundStyle(.secondary) }
                    Spacer()
                }
                Text("Allow Shortcuts Events to show original shortcut icons and colors. For scripts, open the target app, select it below and request access.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Picker("Target App", selection: $selection) {
                        Text("Choose a running app").tag("")
                        ForEach(apps.keys.sorted { (apps[$0] ?? "") < (apps[$1] ?? "") }, id: \.self) { id in
                            Text(verbatim: apps[id] ?? id).tag(id)
                        }
                    }.labelsHidden().disabled(checking)
                    if status == OSStatus(errAEEventNotPermitted) {
                        Button("System Settings…") { center.open("Privacy_Automation") }
                    } else if status != OSStatus(noErr) {
                        Button("Request Access") { check(prompt: true) }
                            .disabled(selection.isEmpty || checking)
                    }
                }
                if checking { Text("Waiting for permission from macOS…").foregroundStyle(.secondary) }
                else if status == OSStatus(errAEEventNotPermitted) {
                    Text("Enable the selected app under MyMac in Automation.").foregroundStyle(.orange)
                } else if let status, status != OSStatus(noErr), status != OSStatus(errAEEventWouldRequireUserConsent) {
                    Text("Open the target app and retry. System error \(Int(status)).").foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 4)
        .onChange(of: activity, initial: true) { _, state in
            guard state != .inactive || apps.isEmpty else { return }
            var available = ["com.apple.shortcuts.events": "Shortcuts Events"]
            for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
                guard let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier else { continue }
                available[id] = app.localizedName ?? id
            }
            apps = available
            if apps[selection] == nil { selection = ""; status = nil }
            else if !checking { check(prompt: false) }
        }
        .onChange(of: selection) { _, _ in check(prompt: false) }
    }

    private func check(prompt: Bool) {
        let id = selection
        status = nil
        guard !id.isEmpty else { return }
        checking = true
        Task {
            let result = await Task.detached {
                if prompt && id == "com.apple.shortcuts.events",
                   NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty {
                    let options = NSWorkspace.OpenConfiguration()
                    options.activates = false
                    let url = URL(fileURLWithPath: "/System/Library/CoreServices/Shortcuts Events.app")
                    _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: options)
                }
                let target = NSAppleEventDescriptor(bundleIdentifier: id)
                return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, prompt)
            }.value
            if id == selection { status = result }
            checking = false
        }
    }
}
