import SwiftUI

struct BatteryPanel: View {
    let model: RemoteViewModel
    private let remote = SystemController.shared
    @State private var message: String?

    var body: some View {
        Form {
            if !remote.connected {
                Section {
                    Text(model.statusText)
                    Button("Reconnect") { remote.reconnect() }
                }
            }
            Section {
                LabeledContent("Battery", value: remote.cache?.battery ?? "—")
                LabeledContent("Power Source", value: localizedMessage(remote.cache?.state.power.rawValue ?? "unknown"))
                if let time = remote.cache?.time { LabeledContent("Last updated") { Text(time, style: .time) } }
            } footer: {
                if let message { Text(message) }
            }
        }
        .navigationTitle("Battery")
        .task(id: remote.connected) {
            message = nil
            guard remote.connected else { return }
            let result = await remote.requestFromUI(.status)
            if !Task.isCancelled { message = result.reason.map(localizedMessage) }
        }
    }
}
