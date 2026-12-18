import SwiftUI

/// Control Center temporarily makes the scene inactive while it is still visible.
/// Reserve redaction of ordinary page content for the background snapshot.
private struct BackgroundPrivacy: ViewModifier {
    @Environment(\.scenePhase) private var phase
    let enabled: Bool

    func body(content: Content) -> some View {
        content.privacySensitive(enabled && phase == .background)
    }
}

extension View {
    func privateInBackground(_ enabled: Bool = true) -> some View {
        modifier(BackgroundPrivacy(enabled: enabled))
    }
}
