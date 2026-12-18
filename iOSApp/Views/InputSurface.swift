import SwiftUI

struct InputSurface: View {
    let tool: SettingsItem
    let model: RemoteViewModel
    let open: (SettingsItem) -> Void

    var body: some View {
        Group {
            if tool == .remote {
                DPadOverlay(model: model)
            } else {
                trackpad
            }
        }
        .navigationTitle(tool.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var trackpad: some View {
        VStack(spacing: 8) {
            if !model.isConnected {
                Text(model.statusText).font(.footnote).foregroundStyle(.secondary)
            }
            TrackpadView(model: model, insets: EdgeInsets())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .ignoresSafeArea(.keyboard)
        .defersSystemGestures(on: .bottom)
        .toolbar {
            ToolbarItem(placement: .bottomBar) { Spacer() }
            ToolbarItemGroup(placement: .bottomBar) {
                Button("Keyboard", systemImage: "keyboard") { open(.keyboard) }
                    .disabled(!model.isConnected)
                missionControl
                Button("Spotlight", systemImage: "magnifyingglass") { open(.spotlight) }
                    .disabled(!model.isConnected)
            }
            ToolbarItem(placement: .bottomBar) { Spacer() }
        }
    }

    // The same touch must never both change Spaces and open Mission Control.
    private var missionControl: some View {
        Image(systemName: "rectangle.3.group")
            .frame(width: 76, height: 44)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { gesture in
                let delta = gesture.translation
                if abs(delta.width) >= 24 && abs(delta.width) > abs(delta.height) {
                    model.swipe(delta.width < 0 ? .left : .right)
                } else if hypot(delta.width, delta.height) < 10 {
                    model.swipe(.up)
                }
            })
            .accessibilityLabel("Mission Control")
            .accessibilityHint("Swipe left or right to switch desktops.")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.swipe(.up) }
            .accessibilityAction(named: "Previous Desktop") { model.swipe(.right) }
            .accessibilityAction(named: "Next Desktop") { model.swipe(.left) }
            .disabled(!model.isConnected)
    }
}
