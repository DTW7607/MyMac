import AppKit
import RemoteProtocol
import RemoteServerCore
import SwiftUI

struct ControlSettings: View {
    @Bindable var model: ServerViewModel
    @State private var operations: [LocalOperation] = []
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                HStack {
                    Label("Permissions", systemImage: "hand.raised.fill")
                    Spacer()
                    if model.permissions.ready { Text("Allowed").foregroundStyle(.secondary) }
                    else { Text("Review Mac permissions").foregroundStyle(.orange) }
                    Button("Review…") { model.permissions.show() }
                }
            }
            if let message { Text(localizedMessage(message)).foregroundStyle(.secondary) }
            UnlockSettings(model: model)
            Section("Mac Shortcuts") {
                Text("Paired devices can run all current and future shortcuts on this Mac, even when the iPhone is locked.")
                Link("Open Shortcuts", destination: URL(string: "shortcuts://")!)
            }
            Section("Authorized scripts") {
                ForEach(operations) { action in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(action.name)
                            let device = model.approvedDevices.first { $0.id == action.device }
                            Text("\(localizedMessage(action.kind.rawValue)) · \(device?.name ?? String(localized: "Removed device"))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Revoke", role: .destructive) {
                            Task {
                                do {
                                    try await model.control.configure(action, remove: true)
                                    await refresh()
                                } catch { message = "Could not revoke action. Retry before closing." }
                            }
                        }
                    }
                }
                Button("Authorize Script…") { model.addingAction = true }
                    .disabled(!model.canAuthorize)
                Text("Each script is available only to the device you choose.")
                    .foregroundStyle(.secondary).font(.caption)
            }
            Button("Refresh") { Task { await refresh() } }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 560)
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refresh() }
        }
        .sheet(isPresented: $model.addingAction, onDismiss: { Task { await refresh() } }) {
            ActionEditor(model: model)
        }
    }

    private func refresh() async {
        message = nil
        do { operations = try await model.control.operations() }
        catch { message = "Unable to load authorized scripts." }
    }
}

private struct UnlockSettings: View {
    let model: ServerViewModel
    @State private var selected: UUID?
    @State private var owner: UUID?
    @State private var password = ""
    @State private var saving = false
    @State private var failure = false
    private var phones: [PairedDevice] { model.approvedDevices.filter { $0.scope == .phone } }

    var body: some View {
        Section("Remote Unlock") {
            if let owner {
                LabeledContent("Authorized iPhone", value: phones.first { $0.id == owner }.map {
                    "\($0.name) · \($0.shortID)"
                } ?? String(localized: "Removed device"))
                Button("Disable and Delete Password", role: .destructive) { save(nil) }
                    .disabled(saving)
            } else {
                Picker("iPhone", selection: $selected) {
                    Text("Choose a paired iPhone").tag(UUID?.none)
                    ForEach(phones) { phone in
                        Text(verbatim: "\(phone.name) · \(phone.shortID)").tag(Optional(phone.id))
                    }
                }
                SecureField("Mac login password", text: $password)
                    .privacySensitive()
                Button("Enable Remote Unlock") {
                    guard let selected, phones.contains(where: { $0.id == selected }) else { return }
                    save(selected)
                }.disabled(saving || password.isEmpty || selected == nil)
            }
            if failure { Text("Could not update Remote Unlock. Check Keychain access.").foregroundStyle(.red) }
            Text("The login password stays in this Mac’s Keychain. Only the selected phone can request an unlock after identity verification. Requires Accessibility.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .task(id: phones.map(\.id)) {
            do { owner = try await model.control.authorizedPhone() }
            catch { failure = true }
        }
        .onDisappear { password = "" }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in password = "" }
    }

    private func save(_ id: UUID?) {
        let value = password
        password = ""
        saving = true
        failure = false
        Task {
            defer { saving = false }
            do {
                try await model.control.configureUnlock(phone: id, password: value)
                owner = id
                selected = nil
            } catch { failure = true }
        }
    }
}

private struct ActionEditor: View {
    let model: ServerViewModel
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var kind = LocalOperation.Kind.shell
    @State private var target = ""
    @State private var input = ""
    @State private var accepts = false
    @State private var returnsOutput = false
    @State private var device: UUID?
    @State private var message: String?
    @State private var saving = false
    private var devices: [PairedDevice] { model.approvedDevices.filter { $0.scope != nil } }

    var body: some View {
        VStack {
            Form {
                TextField("Action name", text: $name)
                Picker("Allow on", selection: $device) {
                    Text("Choose device").tag(UUID?.none)
                    ForEach(devices) { item in
                        Text("\(item.name) · \(item.shortID)").tag(Optional(item.id))
                    }
                }
                Picker("Run", selection: $kind) {
                    ForEach(LocalOperation.Kind.allCases.filter { $0 != .shortcut }, id: \.self) { Text(localizedMessage($0.rawValue)) }
                }.onChange(of: kind) { _, _ in target = "" }
                LabeledContent("Script") {
                    Text((target as NSString).lastPathComponent).lineLimit(1)
                    Button("Choose File…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = false
                        if panel.runModal() == .OK, let url = panel.url { target = url.path }
                    }
                }
                Text("Only grant access to trusted scripts. Input is read from stdin. Changed scripts need new approval.")
                    .font(.caption).foregroundStyle(.secondary)
                SecureField("Optional default input", text: $input)
                if devices.contains(where: { $0.id == device && $0.scope == .phone }) {
                    Toggle("Accept remote text or JSON input", isOn: $accepts)
                }
                Toggle("Return output to this device", isOn: $returnsOutput)
                Text("This action runs with your Mac account’s permissions, including when the phone is locked.")
                if let message { Text(localizedMessage(message)).foregroundStyle(.red) }
            }.formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Authorize") { save() }.disabled(name.isEmpty || target.isEmpty || device == nil)
            }.padding([.horizontal, .bottom])
        }
        .frame(width: 510, height: 540).disabled(saving)
        .onAppear {
            if devices.count == 1 { device = devices.first?.id }
        }
    }

    private func save() {
        guard let selected = devices.first(where: { $0.id == device }) else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                let item = try LocalOperation(name: name, device: selected.id, kind: kind, target: target,
                                              defaultInput: input.isEmpty ? nil : input,
                                              acceptsInput: accepts && selected.scope == .phone,
                                              returnsOutput: returnsOutput)
                try await model.control.configure(item)
                dismiss()
            } catch { message = "Check the file, name, and size. Use a unique name per device." }
        }
    }
}
