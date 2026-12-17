import RemoteClientCore
import RemoteProtocol
import SwiftUI

struct DPadOverlay: View {
    let model: RemoteViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var armed = false
    @State private var armTask: Task<Void, Never>?

    private var surface: Color { Color(uiColor: .secondarySystemGroupedBackground) }

    var body: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground)
                .ignoresSafeArea()
                .onTapGesture(perform: backdropTapped)
                .accessibilityHidden(true)
            GeometryReader { proxy in
                let wide = proxy.size.width > proxy.size.height
                let diameter = wide
                    ? min(290, proxy.size.height - 28, proxy.size.width * 0.43)
                    : min(324, proxy.size.width - 48, max(172, proxy.size.height - 284))
                let layout = wide ? AnyLayout(HStackLayout(spacing: 36)) : AnyLayout(VStackLayout(spacing: 28))
                VStack(spacing: 20) {
                    if !wide && proxy.size.height > 540 {
                        Label(model.statusText, systemImage: "laptopcomputer")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    layout {
                        pad(size: max(168, diameter))
                        playback(width: min(310, max(268, diameter)))
                    }
                    .opacity(model.isConnected ? 1 : 0.35)
                    .disabled(!model.isConnected || phase != .active)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if armed {
                Text("Tap again to close")
                    .font(.footnote)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .frame(maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityAction(.escape) { dismiss() }
        .onDisappear { armTask?.cancel() }
    }

    private func backdropTapped() {
        if armed { dismiss(); return }
        armed = true
        armTask?.cancel()
        armTask = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { armed = false }
        }
    }

    private func pad(size: CGFloat) -> some View {
        let outline = RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
        return ZStack {
            let step = size * 0.348
            direction(.up, "chevron.up", "Up", size: size).offset(y: -step)
            direction(.right, "chevron.right", "Right", size: size).offset(x: step)
            direction(.down, "chevron.down", "Down", size: size).offset(y: step)
            direction(.left, "chevron.left", "Left", size: size).offset(x: -step)
            let center = size * 0.39
            DPadKey(shape: Circle(), size: CGSize(width: center, height: center),
                    command: .mid, symbol: "space", label: "Space",
                    fill: Color(uiColor: .tertiarySystemFill), iconSize: center * 0.27, model: model)
        }
        .frame(width: size, height: size)
        .background(surface)
        .clipShape(outline)
        .contentShape(outline)
    }

    private func direction(_ command: Command, _ symbol: String, _ label: String, size: CGFloat) -> some View {
        let side = max(44, size * 0.29)
        return DPadKey(shape: Circle(), size: CGSize(width: side, height: side), command: command,
                       symbol: symbol, label: label, fill: .clear,
                       iconSize: min(26, size * 0.105), model: model)
    }

    private func playback(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            rocker(.brightnessUp, .brightnessDown, symbol: "sun.max.fill",
                   upLabel: "Brightness up", downLabel: "Brightness down")
            Spacer(minLength: 8)
            VStack(spacing: 16) {
                DPadKey(shape: Circle(), size: CGSize(width: 90, height: 90), command: .playPause,
                        symbol: "playpause.fill", label: "Play / Pause", fill: .primary,
                        prominent: true, iconSize: 30, model: model)
                HStack(spacing: 0) {
                    DPadKey(shape: Rectangle(), size: CGSize(width: 54, height: 54), command: .previousTrack,
                            symbol: "backward.end.fill", label: "Previous track", fill: .clear,
                            iconSize: 18, model: model)
                    DPadKey(shape: Rectangle(), size: CGSize(width: 54, height: 54), command: .nextTrack,
                            symbol: "forward.end.fill", label: "Next track", fill: .clear,
                            iconSize: 18, model: model)
                }
                .background(surface, in: Capsule())
                .clipShape(Capsule())
            }
            Spacer(minLength: 8)
            rocker(.volumeUp, .volumeDown, symbol: "speaker.wave.2.fill",
                   upLabel: "Volume up", downLabel: "Volume down")
        }
        .frame(width: width)
    }

    private func rocker(_ up: Command, _ down: Command, symbol: String,
                        upLabel: String, downLabel: String) -> some View {
        VStack(spacing: 0) {
            DPadKey(shape: Rectangle(), size: CGSize(width: 68, height: 67), command: up,
                    symbol: "plus", label: upLabel, fill: .clear,
                    iconSize: 22, iconWeight: .medium, repeats: true, model: model)
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(height: 26)
                .accessibilityHidden(true)
            DPadKey(shape: Rectangle(), size: CGSize(width: 68, height: 67), command: down,
                    symbol: "minus", label: downLabel, fill: .clear,
                    iconSize: 22, iconWeight: .medium, repeats: true, model: model)
        }
        .background(surface, in: Capsule())
        .clipShape(Capsule())
    }
}

private struct DPadKey<S: Shape>: View {
    let shape: S
    let size: CGSize
    let command: Command
    let symbol: String
    let label: String
    let fill: Color
    var prominent = false
    var iconSize: CGFloat = 26
    var iconWeight = Font.Weight.semibold
    var repeats = false
    let model: RemoteViewModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPressed = false

    var body: some View {
        ZStack {
            shape.fill(fill)
            Circle()
                .fill(prominent ? Color.secondary : Color.accentColor.opacity(0.14))
                .frame(width: min(62, size.width - 6), height: min(62, size.height - 6))
                .opacity(isPressed ? 1 : 0)
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: iconWeight))
                .foregroundStyle(prominent ? Color(uiColor: .systemBackground) : isPressed ? .accentColor : .primary)
                .scaleEffect(isPressed && !reduceMotion ? 0.88 : 1)
        }
        .frame(width: size.width, height: size.height)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: isPressed)
        .overlay {
            RemoteKeyTouch(command: command, repeats: repeats, model: model, highlighted: $isPressed)
        }
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(localizedMessage(label)))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.tap(command) }
    }
}

/// Passive touches let UIKit's interactive pop recognizers see the entire
/// swipe. No zero-distance pan recognizer competes with navigation.
private struct RemoteKeyTouch: UIViewRepresentable {
    let command: Command
    let repeats: Bool
    let model: RemoteViewModel
    @Binding var highlighted: Bool

    func makeUIView(context: Context) -> KeyView {
        let view = KeyView()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: KeyView, context: Context) {
        view.key = self
        view.isUserInteractionEnabled = context.environment.isEnabled && model.isConnected
        if !view.isUserInteractionEnabled { view.cancelPress() }
    }

    static func dismantleUIView(_ view: KeyView, coordinator: ()) {
        view.cancelPress()
    }

    final class KeyView: UIView {
        var key: RemoteKeyTouch?
        private var press = RemoteKeyPress()
        private var timer: Task<Void, Never>?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = touches.first, let key, key.model.isConnected, !press.isActive else { return }
            press.begin(at: touch.location(in: self))
            key.highlighted = true
            // Media transport buttons are single actions, even when held.
            guard key.repeats || [.left, .right, .up, .down, .mid].contains(key.command) else { return }
            timer = Task { [weak self] in
                do { try await Task.sleep(for: RemoteKeyPress.holdDuration) } catch { return }
                guard let self, self.window != nil, self.isUserInteractionEnabled,
                      key.model.isConnected, self.press.hold() == .beginHold else { return }
                if key.repeats {
                    key.model.tap(key.command)
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                        guard self.press.isActive, key.model.isConnected else { return }
                        key.model.tap(key.command, feedback: false)
                    }
                } else {
                    key.model.press(key.command)
                }
            }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = touches.first, press.isActive else { return }
            let point = touch.location(in: self)
            let result = press.move(to: point, inside: bounds.contains(point))
            if !press.isActive { finish(result) }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = touches.first, press.isActive else { return }
            let point = touch.location(in: self)
            finish(press.lift(at: point, inside: bounds.contains(point)))
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            cancelPress()
        }

        func cancelPress() {
            guard press.isActive else { return }
            finish(press.cancel())
        }

        private func finish(_ action: RemoteKeyPress.Action?) {
            timer?.cancel()
            timer = nil
            guard let key else { return }
            key.highlighted = false
            if action == .tap && isUserInteractionEnabled { key.model.tap(key.command) }
            if action == .endHold && !key.repeats { key.model.release(key.command) }
        }
    }
}
