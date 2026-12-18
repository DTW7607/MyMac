import AppKit
import RemoteProtocol

// macOS owns the window, drawing and fade. No app overlay, or relative
// key presses that would change the absolute slider target a second time.

@objc private protocol OSDDisplay {
    @objc(showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:)
    func show(_ image: Int64, display: UInt32, priority: UInt32, fade: UInt32,
              filled: UInt32, total: UInt32, locked: Bool)
}

@MainActor
enum SystemHUD {
    private static var connection: NSXPCConnection?

    private static func service() -> NSXPCConnection {
        if let connection { return connection }
        let service = NSXPCConnection(machServiceName: "com.apple.OSDUIHelper")
        service.remoteObjectInterface = NSXPCInterface(with: OSDDisplay.self)
        service.invalidationHandler = { [weak service] in
            Task { @MainActor in
                if connection === service { connection = nil }
            }
        }
        connection = service
        service.resume()
        return service
    }

    static func show(_ kind: SliderChannel, percent: Int) {
        guard (0...100).contains(percent) else { return }
        let connection = service()
        let helper = connection.remoteObjectProxyWithErrorHandler { [weak connection] _ in
            connection?.invalidate()
        } as? OSDDisplay
        let symbol: Int64 = kind == .brightness ? 1 : (percent == 0 ? 4 : 3)
        helper?.show(symbol, display: CGMainDisplayID(), priority: 500, fade: 1000,
                     filled: UInt32(percent), total: 100, locked: false)
    }
}
