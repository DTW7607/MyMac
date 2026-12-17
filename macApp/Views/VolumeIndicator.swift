import AppKit
import SwiftUI

/// Visual feedback for muted outputs and Macs without input permission.
@MainActor
final class VolumeIndicator {
    static let shared = VolumeIndicator()
    private var dismissal: Task<Void, Never>?
    private let panel: NSPanel = {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 248, height: 54),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        return panel
    }()

    func show(_ level: Int) {
        guard let frame = NSScreen.main?.visibleFrame else { return }
        dismissal?.cancel()
        let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.contentView = NSHostingView(rootView: VolumeCapsule(level: level))
        panel.setFrameOrigin(NSPoint(x: frame.midX - 124, y: frame.minY + 56))
        panel.alphaValue = motion && !panel.isVisible ? 0 : 1
        panel.orderFrontRegardless()
        fade(to: 1, duration: motion ? 0.12 : 0)
        dismissal = Task {
            do {
                try await Task.sleep(for: .milliseconds(1200))
                fade(to: 0, duration: motion ? 0.2 : 0)
                try await Task.sleep(for: .milliseconds(210))
                panel.orderOut(nil)
            } catch { }
        }
    }

    private func fade(to value: CGFloat, duration: Double) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            panel.animator().alphaValue = value
        }
    }
}

private struct VolumeCapsule: View {
    let level: Int
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "speaker.wave.3.fill", variableValue: Double(level) / 100)
                .font(.system(size: 18)).frame(width: 24)
            HStack(spacing: 1) {
                ForEach(0..<16, id: \.self) { index in
                    Rectangle().fill(.white.opacity(index * 100 < level * 16 ? 1 : 0.25))
                }
            }.frame(height: 4).clipShape(Capsule())
        }
        .padding(.horizontal, 21).frame(width: 248, height: 54)
        .foregroundStyle(.white).background(.black.opacity(0.72), in: Capsule())
        .background(.regularMaterial, in: Capsule()).environment(\.colorScheme, .dark)
        .overlay(Capsule().strokeBorder(.white.opacity(0.18)))
    }
}
