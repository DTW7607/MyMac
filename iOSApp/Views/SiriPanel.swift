import RemoteClientCore
import RemoteProtocol
import SwiftUI

/// SwiftUI owns the search bar, focus and cancel action.
struct SiriPanel: ViewModifier {
    @Binding var active: Bool
    let enabled: Bool
    private let remote = SystemController.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.verticalSizeClass) private var height
    @State private var conversation = SiriConversation()
    @State private var dictation = SiriDictation()
    @State private var opening: Task<Void, Never>?
    @State private var request: Task<Void, Never>?
    @State private var session: UUID?

    private var draft: String { conversation.draft }
    private var canUseMac: Bool {
        enabled && phase == .active && remote.approvedMac != nil && remote.recovery.mac == nil
    }
    private var canSend: Bool {
        active && canUseMac && conversation.canPrepare(on: remote.approvedMac)
    }

    func body(content: Content) -> some View {
        content
            .background(SearchSession(active: $active, dictation: dictation, empty: draft.isEmpty))
            .background {
                SiriAccessories(enabled: canUseMac && !conversation.sending, listening: dictation.listening,
                            empty: draft.isEmpty, action: toggleVoice)
            }
            .safeAreaInset(edge: .bottom) {
                if active {
                    VStack(alignment: .trailing, spacing: 8) {
                        if remote.reconnecting || conversation.sending || !conversation.answer.isEmpty
                            || conversation.error != nil || dictation.error != nil || conversation.prompt.utf8.count > 1024 {
                            response
                        }
                        if !draft.isEmpty && (dictation.listening || conversation.hasSendableDraft) {
                            Button {
                                if dictation.listening { dictation.stop() } else { send() }
                            } label: {
                                Image(systemName: dictation.listening ? "mic.fill" : "arrow.up")
                                    .font(.title3.weight(.medium))
                                    .frame(width: 44, height: 44)
                                    .background(.blue, in: Circle()).foregroundStyle(.white)
                            }
                            .accessibilityLabel(dictation.listening ? Text("Stop Dictation") : Text("Ask Siri"))
                            .disabled(!dictation.listening && !canSend)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
                }
            }
            .searchable(text: Binding(get: { draft }, set: { value in
                // A system overlay can temporarily dismiss the search field.
                if phase == .active || !value.isEmpty { conversation.draft = value }
            }), prompt: "Type to Siri")
            .searchDictationBehavior(.inline(activation: .onSelect))
            .onSubmit(of: .search, send)
            .onChange(of: active) {
                if active { open() } else { close() }
            }
            .onChange(of: draft) {
                if draft.isEmpty && dictation.listening { dictation.stop() }
            }
            .onChange(of: phase) {
                if phase == .background {
                    active = false
                } else if phase == .inactive {
                    if !dictation.authorizing { dictation.stop() }
                    opening?.cancel()
                    opening = nil
                    if conversation.resignActive() { request?.cancel() }
                }
            }
            .onChange(of: remote.session) {
                guard active else { return }
                cancelTasks()
                session = nil
                conversation.interrupt()
            }
            .onChange(of: remote.approvedMac ?? remote.recovery.mac) { _, mac in
                if active && mac != conversation.mac { active = false }
            }
            .onChange(of: enabled) { if !enabled { active = false } }
            .onDisappear { active = false; close() }
    }

    private func toggleVoice() {
        if dictation.listening {
            dictation.stop()
            return
        }
        guard canUseMac, !conversation.sending, draft.isEmpty else { return }
        active = true
        conversation.clearReply()
        dictation.start { conversation.draft = $0 }
    }

    private var response: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: height == .compact ? 6 : 10) {
                if !conversation.question.isEmpty {
                    Text(verbatim: conversation.question)
                        .font(.subheadline.weight(.medium))
                        .textSelection(.enabled)
                    Divider()
                }
                if !conversation.answer.isEmpty {
                    Text(verbatim: conversation.answer)
                        .font(.body)
                        .textSelection(.enabled)
                    if conversation.truncated {
                        Text("See the full reply on your Mac.").font(.footnote)
                    }
                }
                if remote.reconnecting || conversation.sending {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small).tint(.primary).accessibilityHidden(true)
                        if remote.reconnecting { Text("Reconnecting…") }
                        else { Text("Waiting for Siri…") }
                    }
                    .font(.body.weight(.medium))
                }
                if let message = dictation.error ?? conversation.error.map(localizedMessage) { Text(verbatim: message) }
                if conversation.prompt.utf8.count > 1024 { Text("Input is too long.") }
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, height == .compact ? 8 : 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: height == .compact ? 80 : 205)
        .fixedSize(horizontal: false, vertical: true)
        .searchResultsGlass()
        .privateInBackground()
    }

    private func open() {
        guard canUseMac, let mac = remote.approvedMac else { active = false; return }
        conversation.begin(on: mac)
        let original = remote.session
        session = original
        opening = Task {
            let result = await remote.requestFromUI(.openSiri)
            guard !Task.isCancelled, original == remote.session else { return }
            opening = nil
            if result.status != .completed && !conversation.sending && result != .disconnected {
                conversation.error = result.summary
            }
        }
    }

    private func cancelTasks() {
        dictation.stop()
        opening?.cancel()
        opening = nil
        request?.cancel()
        request = nil
    }

    private func close() {
        cancelTasks()
        if session == remote.session { remote.client.dismissSiri() }
        session = nil
        conversation = SiriConversation()
    }

    private func send() {
        guard canSend, let text = conversation.prepare(on: remote.approvedMac) else { return }
        dictation.stop()
        let original = remote.session
        // After a reconnect only an explicit send starts another Mac session.
        session = original
        request = Task {
            await opening?.value
            guard !Task.isCancelled, active, original == remote.session else { return }
            let result = await remote.requestFromUI(.askSiri(text: text)) {
                conversation.submit(on: remote.approvedMac)
            }
            guard !Task.isCancelled, original == remote.session else { return }
            request = nil
            conversation.finish(result)
            if result.status == .sent && draft.isEmpty { active = false }
        }
    }
}

private struct SearchSession: View {
    @Binding var active: Bool
    let dictation: SiriDictation
    let empty: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.isSearching) private var isSearching
    @Environment(\.dismissSearch) private var dismissSearch

    var body: some View {
        Color.clear
            .onChange(of: dictation.listening) {
                if phase == .active && !dictation.listening && !isSearching && dictation.error == nil && empty {
                    active = false
                }
            }
            .onChange(of: isSearching) {
                guard phase == .active else { return }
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
