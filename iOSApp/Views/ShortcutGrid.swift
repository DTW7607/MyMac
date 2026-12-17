import RemoteProtocol
import SwiftUI

struct ShortcutGrid: View {
    let model: RemoteViewModel
    private let remote = SystemController.shared
    @Environment(\.dynamicTypeSize) private var type
    @State private var query = ""
    @State private var selected: ActionReference?
    @State private var input = ""
    @State private var loading = false
    @State private var loaded = false
    @State private var running: UUID?
    @State private var error: String?
    @State private var output: String?
    @State private var completed: UUID?

    private var visible: [ActionReference] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return remote.actions.filter { text.isEmpty || $0.name.localizedStandardContains(text) }
    }

    var body: some View {
        let items = visible
        ScrollView {
            if !remote.connected {
                ContentUnavailableView {
                    Label("Offline", systemImage: "laptopcomputer")
                } description: {
                    Text(model.statusText)
                } actions: {
                    Button("Reconnect") { remote.reconnect() }
                }
            } else {
                if let error {
                    VStack(spacing: 8) {
                        Text(error).foregroundStyle(.secondary)
                        Button("Try Again") { Task { await reload() } }
                    }
                }
                if remote.actions.isEmpty {
                    if loading || !loaded {
                        ProgressView("Waiting for Mac…").padding(.top, 60)
                    } else if error == nil {
                        ContentUnavailableView("Shortcuts", systemImage: "square.stack.3d.up.fill",
                            description: Text("Create a shortcut in Shortcuts on your Mac, or authorize a local script in LazyRemote."))
                    }
                } else if items.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    let columns = type.isAccessibilitySize
                        ? [GridItem(.flexible())]
                        : [GridItem(.adaptive(minimum: 142), spacing: 12)]
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(items) { action in
                            tile(action)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle("Shortcuts")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, prompt: "Search")
        .refreshable { await reload() }
        .task(id: remote.connected) {
            if remote.connected { await reload() }
            else { selected = nil; input = ""; error = nil; loaded = false }
        }
        .sheet(item: $selected, onDismiss: { input = "" }) { action in
            NavigationStack {
                Form {
                    Section {
                        Label(action.name, systemImage: artwork(action).symbol)
                            .font(.headline).privacySensitive()
                        TextField("Optional text or JSON", text: $input, axis: .vertical)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    } footer: {
                        if input.utf8.count > 2048 { Text("Input is too long.") }
                    }
                    Button("Run on Mac", systemImage: "play.fill") { run(action) }
                        .disabled(!remote.connected || running != nil || input.utf8.count > 2048)
                }
                .navigationTitle("Shortcuts")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", systemImage: "xmark") { selected = nil }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: Binding(get: { output != nil }, set: { if !$0 { output = nil } })) {
            NavigationStack {
                ScrollView {
                    Text(verbatim: output ?? "").textSelection(.enabled).privacySensitive()
                        .frame(maxWidth: .infinity, alignment: .leading).padding()
                }
                .navigationTitle("Result")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { output = nil } }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func tile(_ action: ActionReference) -> some View {
        let theme = artwork(action)
        return Button {
            input = ""
            selected = action
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: theme.symbol).font(.title2.weight(.semibold))
                    Spacer()
                    if running == action.id {
                        ProgressView().tint(.white).frame(width: 30, height: 30)
                    } else {
                        Image(systemName: completed == action.id ? "checkmark" : "ellipsis")
                            .font(.body.bold())
                            .frame(width: 30, height: 30)
                            .background(.white.opacity(0.22), in: Circle())
                    }
                }
                Spacer(minLength: 0)
                Text(verbatim: action.name)
                    .font(.headline)
                    .lineLimit(type.isAccessibilitySize ? nil : 2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.white)
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 122, alignment: .leading)
            .background(theme.color.gradient, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(running == action.id)
        .accessibilityLabel(Text(verbatim: action.name))
        .accessibilityValue(running == action.id ? Text("Waiting for Mac…") : Text(""))
        .privacySensitive()
    }

    // macOS supplies only the identifier and name. Keep the artwork stable across reloads.
    private func artwork(_ action: ActionReference) -> (symbol: String, color: Color) {
        let themes: [(String, Color)] = [
            ("square.stack.3d.up.fill", .indigo), ("bolt.fill", Color(red: 0.08, green: 0.50, blue: 0.48)),
            ("command", Color(red: 0.82, green: 0.22, blue: 0.40)), ("star.fill", .purple),
            ("wand.and.stars", Color(red: 0.16, green: 0.41, blue: 0.82)),
            ("sparkles", Color(red: 0.81, green: 0.34, blue: 0.10))
        ]
        return themes[Int(action.id.uuid.0) % themes.count]
    }

    private func reload() async {
        guard remote.connected, !loading else { return }
        loading = true
        defer { loading = false }
        let result = await remote.requestFromUI(.actions)
        if !Task.isCancelled {
            loaded = true
            error = result.reason.map(localizedMessage)
        }
    }

    private func run(_ action: ActionReference) {
        guard running == nil, remote.connected else { return }
        let argument = input.isEmpty ? nil : input
        input = ""
        selected = nil
        completed = nil
        running = action.id
        Task {
            let result = await remote.requestFromUI(.run(id: action.id, input: argument))
            running = nil
            if result.status == .completed && (result.output ?? "").isEmpty {
                completed = action.id
                try? await Task.sleep(for: .seconds(2))
                if completed == action.id { completed = nil }
            } else {
                output = result.output ?? localizedMessage(result.summary)
            }
        }
    }
}
