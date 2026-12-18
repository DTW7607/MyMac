import RemoteProtocol
import SwiftUI

@main
struct MyMacApp: App {
    @State private var model = RemoteViewModel()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        #if DEBUG
        IntentDiagnostics.runIfRequested()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .task { if scenePhase == .active { model.start() } }
        }
        .onChange(of: scenePhase) { previous, phase in
            RemoteLog(category: "client").info("scene \(previous) -> \(phase) connected=\(model.isConnected)")
            switch phase {
            case .active: model.start()
            case .background: model.stop()
            default: break
            }
        }
    }
}
