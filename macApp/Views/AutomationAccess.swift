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
                    Button("Open Settings") { center.open("Privacy_Automation") }
                }
                Text("Only for scripts that control another app. Open that app, select it below and request access. macOS lists LazyRemote in Automation after a request.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Picker("Target App", selection: $selection) {
                        Text("Choose a running app").tag("")
                        ForEach(apps.keys.sorted { (apps[$0] ?? "") < (apps[$1] ?? "") }, id: \.self) { id in
                            Text(verbatim: apps[id] ?? id).tag(id)
                        }
                    }.labelsHidden().disabled(checking)
                    Button("Request Access") { check(prompt: true) }
                        .disabled(selection.isEmpty || checking || status == OSStatus(noErr))
                }
                if checking { Text("Waiting for permission from macOS…").foregroundStyle(.secondary) }
                else if status == OSStatus(errAEEventNotPermitted) {
                    Text("Enable the selected app under LazyRemote in Automation.").foregroundStyle(.orange)
                } else if let status, status != OSStatus(noErr), status != OSStatus(errAEEventWouldRequireUserConsent) {
                    Text("Open the target app and retry. System error \(Int(status)).").foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 4)
        .onChange(of: activity, initial: true) { _, state in
            guard state != .inactive || apps.isEmpty else { return }
            var available: [String: String] = [:]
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
                let target = NSAppleEventDescriptor(bundleIdentifier: id)
                return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, prompt)
            }.value
            if id == selection { status = result }
            checking = false
        }
    }
}
