import RemoteProtocol
import SwiftUI

struct KeyboardSurface: View {
    let model: RemoteViewModel
    @Environment(\.verticalSizeClass) private var sizeClass
    @State private var focused = false
    @State private var composing = false

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { space in
                if space.size.height > 85 {
                    VStack(spacing: 10) {
                        if space.size.height > 158 {
                            Image(systemName: "laptopcomputer")
                                .font(.system(size: 55, weight: .medium))
                                .foregroundStyle(.blue.gradient)
                                .accessibilityHidden(true)
                        }
                        Text(model.statusText)
                            .font(.title3.weight(.semibold))
                            .lineLimit(1).truncationMode(.middle)
                        if model.isConnected {
                            Text("Text appears on your Mac as you type.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 20)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { focused = false }

            let compact = sizeClass == .compact
            let layout = compact ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                HStack(spacing: 8) {
                    LiveTextField(model: model, isFocused: $focused, composing: $composing)
                        .frame(minHeight: 48)
                        .privacySensitive()
                    Button(action: model.sendText) {
                        Image(systemName: "return")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(.blue.gradient, in: Circle())
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Return")
                    .disabled(composing)
                }
                .padding(.leading, 18)
                .padding(.trailing, 8)
                .padding(.vertical, 5)
                if compact {
                    Rectangle().fill(Color(uiColor: .separator)).frame(width: 0.5, height: 28)
                } else {
                    Divider().padding(.horizontal, 16)
                }
                HStack(spacing: 0) {
                    arrow(.left, "arrow.left", "Left")
                    arrow(.up, "arrow.up", "Up")
                    arrow(.down, "arrow.down", "Down")
                    arrow(.right, "arrow.right", "Right")
                }
                .frame(width: compact ? 192 : nil)
                .padding(.horizontal, 6)
                .disabled(composing)
            }
            .buttonStyle(.plain)
            .disabled(!model.isConnected)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 25, style: .continuous))
            .frame(maxWidth: 560)
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    focused.toggle()
                } label: {
                    Image(systemName: focused ? "keyboard.chevron.compact.down" : "keyboard")
                }
                .accessibilityLabel(focused ? Text("Hide Keyboard") : Text("Show Keyboard"))
                .disabled(!model.isConnected)
            }
        }
        .onAppear { focused = model.isConnected }
        .onChange(of: model.isConnected) { _, connected in focused = connected }
        .onDisappear { model.resetText() }
    }

    private func arrow(_ command: Command, _ symbol: String, _ title: LocalizedStringKey) -> some View {
        Button { model.moveTextCursor(command) } label: {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(title))
    }
}

/// Mirrors each change of its text to the Mac. Thin shell: the diffing lives in `LiveTextSync`.
private struct LiveTextField: UIViewRepresentable {
    let model: RemoteViewModel
    @Binding var isFocused: Bool
    @Binding var composing: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> BackspaceField {
        let field = BackspaceField()
        field.delegate = context.coordinator
        field.placeholder = String(localized: "Type on Mac…")
        field.accessibilityLabel = String(localized: "Keyboard")
        field.adjustsFontForContentSizeCategory = true
        field.returnKeyType = .default
        field.font = .preferredFont(forTextStyle: .body)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.onEmptyBackspace = { [model] in model.emptyBackspace() }
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: BackspaceField, context: Context) {
        context.coordinator.parent = self
        // Act only when the binding changes: the delegate writes it back asynchronously, so a stale
        // `false` seen mid-focus must not resign the field the user just tapped.
        if isFocused != context.coordinator.lastFocused {
            if isFocused {
                // Stay unacked on failure (e.g. not in a window yet) so the next update retries.
                context.coordinator.lastFocused = field.becomeFirstResponder()
            } else {
                context.coordinator.lastFocused = false
                // Deferred: resigning inside the view update leaves SwiftUI's keyboard inset stale.
                DispatchQueue.main.async { field.resignFirstResponder() }
            }
        }
        // Disconnect or reconnect: the Mac's text is unknown, so start empty.
        if !model.isConnected || context.coordinator.resetCount != model.textResetCount {
            context.coordinator.resetCount = model.textResetCount
            context.coordinator.clear(field)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: BackspaceField, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 200, height: uiView.intrinsicContentSize.height)
    }

    final class BackspaceField: UITextField {
        var onEmptyBackspace: (() -> Void)?

        override func deleteBackward() {
            if (text ?? "").isEmpty { onEmptyBackspace?() }
            super.deleteBackward()
        }

        // Cursor lock (decision 14): the phone cursor always equals the Mac's, at the end.
        override func closestPosition(to point: CGPoint) -> UITextPosition? { endOfDocument }

        // Covers taps, spacebar drag and hardware arrows; composition keeps its own range.
        override var selectedTextRange: UITextRange? {
            get { super.selectedTextRange }
            set {
                if markedTextRange == nil, let end = textRange(from: endOfDocument, to: endOfDocument) {
                    super.selectedTextRange = end
                } else {
                    super.selectedTextRange = newValue
                }
            }
        }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            if action == #selector(UIResponder.select(_:)) || action == #selector(UIResponder.selectAll(_:)) {
                return false
            }
            return super.canPerformAction(action, withSender: sender)
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: LiveTextField
        var resetCount = 0
        var lastFocused = false

        init(_ parent: LiveTextField) { self.parent = parent }

        func clear(_ field: UITextField) {
            guard !(field.text ?? "").isEmpty || parent.composing else { return }
            field.text = ""
            DispatchQueue.main.async { self.parent.composing = false }
            parent.model.resetText()
        }

        @objc func changed(_ field: UITextField) {
            // Japanese/Chinese composition: send only once it commits.
            parent.composing = field.markedTextRange != nil
            guard !parent.composing else { return }
            parent.model.textChanged(field.text ?? "")
        }

        func textFieldDidChangeSelection(_ field: UITextField) {
            // Cursor left the end: mid-text edits would land wrong on the Mac, so re-baseline.
            guard field.markedTextRange == nil, let range = field.selectedTextRange,
                  !range.isEmpty || range.end != field.endOfDocument else { return }
            clear(field)
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            parent.model.sendText()
            return false
        }

        func textFieldDidBeginEditing(_ field: UITextField) {
            DispatchQueue.main.async { self.parent.isFocused = true }
        }

        func textFieldDidEndEditing(_ field: UITextField) {
            clear(field)
            DispatchQueue.main.async { self.parent.isFocused = false }
        }
    }
}
