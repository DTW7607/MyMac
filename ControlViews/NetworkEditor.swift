import RemoteProtocol
import SwiftUI

/// A scanned network already has a name. For manual joins, ask the Mac to
/// determine security before collecting a credential.
struct NetworkEditor: View {
    let network: String?
    let perform: (MacAction) async -> MacResult
    @Environment(\.dismiss) private var dismiss
    @State private var manualName = ""
    @State private var needsPassword = false
    @State private var password = ""
    @State private var saving = false
    @State private var message: String?
    @FocusState private var focus: Field?
    private enum Field { case name, password }

    private var ssid: String { network ?? manualName }
    private var secured: Bool { network != nil || needsPassword }
    private var valid: Bool {
        !saving && (1...32).contains(ssid.utf8.count) && (!secured || (1...256).contains(password.utf8.count))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Image(systemName: "wifi")
                        .resizable().scaledToFit()
                        .frame(width: 92, height: 68)
                        .foregroundStyle(LinearGradient(colors: [
                            Color(red: 0.32, green: 0.61, blue: 1),
                            Color(red: 0.22, green: 0.50, blue: 0.98)
                        ], startPoint: .top, endPoint: .bottom))
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                        .padding(.bottom, 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Group {
                            if let network { Text("Join “\(network)”").privateInBackground() }
                            else { Text("Join Wi-Fi on Mac") }
                        }
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                        if secured {
                            Text("Enter the password to join this Wi-Fi network.")
                                .font(.title3.weight(.medium)).foregroundStyle(.secondary)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 26)

                    VStack(spacing: 0) {
                        if network == nil {
                            TextField("Network name (SSID)", text: $manualName)
                                .focused($focus, equals: .name)
                                .frame(minHeight: 52)
                                .onChange(of: manualName) { _, _ in
                                    needsPassword = false
                                    password = ""
                                    message = nil
                                }
                            if secured { Divider() }
                        }
                        if secured {
                            HStack(spacing: 16) {
                                Text("Password").layoutPriority(1)
                                SecureField("", text: $password)
                                    .accessibilityLabel("Password")
                                    .focused($focus, equals: .password)
                                    .privacySensitive()
                            }
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                            .onTapGesture { focus = .password }
                        }
                    }
                    .padding(.horizontal, 20)
                    .background(Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .disabled(saving)
                    .padding(.bottom, 7)
                    if let message {
                        Text(message).font(.footnote).foregroundStyle(.red).padding(.horizontal, 20)
                    } else if secured {
                        Text("The password is sent securely to your Mac to join this network.")
                            .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 20)
                    }
                }
                .frame(maxWidth: 480, alignment: .leading)
                .padding(.horizontal, 38)
                .padding(.top, 22)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .scrollDismissesKeyboard(.interactively)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.join)
            .onSubmit(send)
            .macWiFiTitle(Text("Wi-Fi"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView().accessibilityLabel("Waiting for Mac…") }
                    else {
                        Button("Connect", systemImage: "checkmark", action: send)
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderedProminent)
                            .disabled(!valid)
                    }
                }
            }
            .interactiveDismissDisabled(saving)
            .onAppear { focus = secured ? .password : .name }
        }
    }

    private func send() {
        guard valid else { return }
        saving = true
        message = nil
        let action: MacAction = secured ? .join(ssid: ssid, password: password) : .joinAutomatic(ssid: ssid)
        Task {
            let result = await perform(action)
            saving = false
            if result.status == .completed || result.status == .sent { dismiss(); return }
            if result == .passwordRequired && !secured {
                needsPassword = true
            } else {
                message = localizedMessage(result.summary)
            }
            focus = secured ? .password : .name
        }
    }
}
