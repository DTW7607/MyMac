import RemoteProtocol
import SwiftUI

/// SwiftUI owns the search bar, focus and cancel action.
struct SiriPanel: ViewModifier {
    @Binding var active: Bool
    let enabled: Bool
    private let remote = SystemController.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.verticalSizeClass) private var height
    @State private var draft = ""
    @State private var dictation = SiriDictation()
    @State private var question = ""
    @State private var answer = ""
    @State private var error: String?
    @State private var truncated = false
    @State private var sending = false
    @State private var opening: Task<Void, Never>?
    @State private var request: Task<Void, Never>?
    @State private var session: UUID?

    private var prompt: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool {
        active && enabled && !sending && remote.connected && !prompt.isEmpty && prompt.utf8.count <= 1024
    }

    func body(content: Content) -> some View {
        content
            .background(SearchSession(active: $active, dictation: dictation, empty: draft.isEmpty))
            .background {
                SiriAccessories(enabled: enabled && !sending, listening: dictation.listening,
                            empty: draft.isEmpty, action: toggleVoice)
            }
            .safeAreaInset(edge: .bottom) {
                if active {
                    VStack(alignment: .trailing, spacing: 8) {
                        if sending || !answer.isEmpty || error != nil || dictation.error != nil || prompt.utf8.count > 1024 {
                            response
                        }
                        if !draft.isEmpty && (dictation.listening || canSend) {
                            Button {
                                if dictation.listening { dictation.stop() } else { send() }
                            } label: {
                                Image(systemName: dictation.listening ? "mic.fill" : "arrow.up")
                                    .font(.title3.weight(.medium))
                                    .frame(width: 44, height: 44)
                                    .background(.blue, in: Circle()).foregroundStyle(.white)
                            }
                            .accessibilityLabel(dictation.listening ? Text("Stop Dictation") : Text("Ask Siri"))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 12)
                }
            }
            .searchable(text: $draft, prompt: "Type to Siri")
            .searchDictationBehavior(.inline(activation: .onSelect))
            .onSubmit(of: .search, send)
            .onChange(of: active) {
                if active { open() } else { close() }
            }
            .onChange(of: draft) {
                if draft.isEmpty && dictation.listening { dictation.stop() }
            }
            .onChange(of: phase) {
                if phase == .background || (phase == .inactive && !dictation.authorizing) { active = false }
            }
            .onChange(of: enabled) { if !enabled { active = false } }
            .onDisappear { active = false; close() }
    }

    private func toggleVoice() {
        if dictation.listening {
            dictation.stop()
            return
        }
        guard enabled, !sending, draft.isEmpty else { return }
        active = true
        error = nil
        answer = ""
        dictation.start { draft = $0 }
    }

    private var response: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if !question.isEmpty {
                    Text(verbatim: question).font(.subheadline).foregroundStyle(.secondary)
                }
                if !answer.isEmpty {
                    Text(verbatim: answer).textSelection(.enabled)
                    if truncated { Text("See the full reply on your Mac.").foregroundStyle(.secondary) }
                }
                if sending { ProgressView("Waiting for Siri…") }
                if let message = dictation.error ?? error { Text(verbatim: message) }
                if prompt.utf8.count > 1024 { Text("Input is too long.") }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: height == .compact ? 80 : 205)
        .fixedSize(horizontal: false, vertical: true)
        .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .privacySensitive()
    }

    private func open() {
        guard session == nil, enabled else { return }
        session = remote.session
        opening = Task {
            let result = await remote.requestFromUI(.openSiri)
            guard !Task.isCancelled, session == remote.session else { return }
            opening = nil
            if result.status != .completed && !sending { error = localizedMessage(result.summary) }
        }
    }

    private func close() {
        dictation.stop()
        opening?.cancel()
        opening = nil
        request?.cancel()
        request = nil
        if session == remote.session { remote.client.dismissSiri() }
        session = nil
        sending = false
        draft = ""
        answer = ""
        question = ""
        error = nil
    }

    private func send() {
        guard canSend, session == remote.session else { return }
        dictation.stop()
        let text = prompt
        question = text
        draft = ""
        answer = ""
        error = nil
        sending = true
        request = Task {
            await opening?.value
            guard !Task.isCancelled, active, enabled, session == remote.session else { return }
            let result = await remote.requestFromUI(.askSiri(text: text))
            guard !Task.isCancelled, session == remote.session else { return }
            sending = false
            if result.status == .completed, let output = result.output {
                answer = output
                truncated = result.truncated == true
            } else if result.status == .sent {
                // Siri closed its UI after accepting an action. Don't imply
                // failure, replay it, or erase a new question being composed.
                if draft.isEmpty { active = false }
                question = ""
            } else {
                error = localizedMessage(result.summary)
            }
        }
    }
}

private struct SearchSession: View {
    @Binding var active: Bool
    let dictation: SiriDictation
    let empty: Bool
    @Environment(\.isSearching) private var isSearching
    @Environment(\.dismissSearch) private var dismissSearch

    var body: some View {
        Color.clear
            .onChange(of: dictation.listening) {
                if !dictation.listening && !isSearching && dictation.error == nil && empty {
                    active = false
                }
            }
            .onChange(of: isSearching) {
                if isSearching { dictation.stop() }
                active = isSearching
            }
            .onChange(of: active) {
                if !active && isSearching { dismissSearch() }
            }
    }
}

/// On iOS the default search field may have no trailing dictation control.
/// Never replace an existing accessory or edit the search bar delegate.
private struct SiriAccessories: UIViewControllerRepresentable {
    let enabled: Bool
    let listening: Bool
    let empty: Bool
    let action: () -> Void

    func makeUIViewController(context: Context) -> Host { Host() }

    func updateUIViewController(_ host: Host, context: Context) {
        host.action = action
        host.button.isEnabled = enabled
        host.button.isHidden = !empty
        host.button.tintColor = listening ? .systemBlue : .label
        host.button.accessibilityLabel = listening ? String(localized: "Stop Dictation") : String(localized: "Dictate")
        host.install()
    }

    final class Host: UIViewController {
        private static let glyph: UIImage = {
            let size = CGSize(width: 23, height: 23)
            let rect = CGRect(origin: .zero, size: size)
            return UIGraphicsImageRenderer(size: size).image { _ in
                UIBezierPath(ovalIn: rect).addClip()
                UIImage(resource: .siriGlyph).draw(in: rect)
            }.withRenderingMode(.alwaysOriginal)
        }()

        let button = UIButton(type: .system)
        var action: (() -> Void)?
        weak var field: UISearchTextField?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            button.frame = CGRect(x: 0, y: 0, width: 44, height: 44)
            button.setImage(UIImage(systemName: "mic"), for: .normal)
            button.addAction(UIAction { [weak self] _ in self?.action?() }, for: .touchUpInside)
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            install()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            install()
        }

        func install() {
            guard viewIfLoaded?.window != nil,
                  let bar = navigationController?.topViewController?.navigationItem.searchController?.searchBar,
                  bar.placeholder == String(localized: "Type to Siri") else { return }
            if bar.image(for: .search, state: .normal) !== Self.glyph {
                bar.setImage(Self.glyph, for: .search, state: .normal)
            }
            let input = bar.searchTextField
            if input.returnKeyType != .send { input.returnKeyType = .send }
            guard input.rightView == nil || input.rightView === button else { return }
            field = input
            if input.rightView == nil { input.rightView = button }
            let mode: UITextField.ViewMode = button.isHidden ? .never : .always
            if input.rightViewMode != mode { input.rightViewMode = mode }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            if field?.rightView === button { field?.rightView = nil }
        }
    }
}
