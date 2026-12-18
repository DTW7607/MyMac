import RemoteProtocol
import SwiftUI

struct ShortcutGrid: View {
    let model: RemoteViewModel
    private let remote = SystemController.shared
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.scenePhase) private var phase
    @State private var query = ""
    @State private var selected: ActionReference?
    @State private var input = ""
    @State private var running: UUID?
    @State private var output: String?
    @State private var completed: UUID?
    private var icons: [UUID: ShortcutArtwork] { remote.artworkCache.items }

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
                if let error = remote.shortcutsError {
                    VStack(spacing: 8) {
                        Text(error).foregroundStyle(.secondary)
                        Button("Try Again") { Task { await remote.refreshShortcuts() } }
                    }
                }
                if remote.actions.isEmpty {
                    if !remote.shortcutsLoaded {
                        ProgressView("Waiting for Mac…").padding(.top, 60)
                    } else if remote.shortcutsError == nil {
                        ContentUnavailableView("Shortcuts", systemImage: "square.stack.3d.up.fill",
                            description: Text("Create a shortcut in Shortcuts on your Mac, or authorize a local script in MyMac."))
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
        .navigationTitle("All Shortcuts")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
        .task(id: phase == .active && remote.connected ? remote.session : nil, priority: .utility) {
            guard phase == .active, remote.connected else { return }
            await remote.pollShortcutCatalog()
        }
        .refreshable { await remote.refreshShortcuts() }
        .onChange(of: remote.session) {
            selected = nil
            input = ""
            output = nil
        }
        .sheet(item: $selected, onDismiss: { input = "" }) { action in
            NavigationStack {
                Form {
                    Section {
                        Label {
                            Text(verbatim: action.name)
                        } icon: {
                            glyph(action).foregroundStyle(artwork(action).color)
                        }
                        .font(.headline).privateInBackground()
                        TextField("Optional text or JSON", text: $input, axis: .vertical)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    } footer: {
                        if input.utf8.count > 2048 { Text("Input is too long.") }
                    }
                    Button("Run on Mac", systemImage: "play.fill") { run(action, argument: input.isEmpty ? nil : input) }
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
                    Text(verbatim: output ?? "").textSelection(.enabled).privateInBackground()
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
            run(action, argument: nil)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    if running == action.id {
                        ProgressView().tint(.white)
                    } else if completed == action.id {
                        Image(systemName: "checkmark").font(.title2.bold())
                    } else {
                        glyph(action).font(.title2.weight(.semibold))
                    }
                    Spacer()
                    Color.clear.frame(width: 30, height: 30)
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
        .disabled(running != nil)
        .accessibilityLabel(Text(verbatim: action.name))
        .accessibilityValue(running == action.id ? Text("Waiting for Mac…") : Text(""))
        .accessibilityHint("Run on Mac")
        .overlay(alignment: .topTrailing) {
            Button {
                input = ""
                selected = action
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.bold())
                    .frame(width: 30, height: 30)
                    .background(.white.opacity(0.22), in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Shortcut Options")
            .accessibilityValue(Text(verbatim: action.name))
            .disabled(running != nil)
            .padding(7)
            .foregroundStyle(.white)
        }
        .privateInBackground()
    }

    @ViewBuilder private func glyph(_ action: ActionReference) -> some View {
        if let alpha = icons[action.id]?.alpha,
           let provider = CGDataProvider(data: alpha as CFData),
           let image = CGImage(width: ShortcutArtwork.side, height: ShortcutArtwork.side,
                               bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: ShortcutArtwork.side,
                               space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) {
            Rectangle().fill(.foreground)
                .mask(Image(decorative: image, scale: 1).renderingMode(.original).resizable().luminanceToAlpha())
                .frame(width: 25, height: 25)
        } else {
            Image(systemName: artwork(action).symbol)
        }
    }

    // Local scripts and Macs without Automation permission retain stable artwork.
    private func artwork(_ action: ActionReference) -> (symbol: String, color: Color) {
        if let rgb = icons[action.id]?.rgb {
            return ("square.stack.3d.up.fill", Color(red: Double(rgb >> 16 & 255) / 255,
                green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255))
        }
        let themes: [(String, Color)] = [
            ("square.stack.3d.up.fill", .indigo), ("bolt.fill", Color(red: 0.08, green: 0.50, blue: 0.48)),
            ("command", Color(red: 0.82, green: 0.22, blue: 0.40)), ("star.fill", .purple),
            ("wand.and.stars", Color(red: 0.16, green: 0.41, blue: 0.82)),
            ("sparkles", Color(red: 0.81, green: 0.34, blue: 0.10))
        ]
        return themes[Int(action.id.uuid.0) % themes.count]
    }

    private func run(_ action: ActionReference, argument: String?) {
        guard running == nil, remote.connected else { return }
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
