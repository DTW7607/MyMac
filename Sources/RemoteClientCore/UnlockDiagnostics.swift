import Foundation
import RemoteProtocol

/// Only pass fixed stages, numeric error codes and status enums. Never log
/// identities, action payloads, localized errors or authentication data.
public enum UnlockDiagnostics {
    private static let log = RemoteLog(category: "screen-control")

    public static func record(_ event: String) {
        log.info(event)
        #if DEBUG && os(iOS)
        guard RemoteService.isolated else { return }
        let entry = "\(Date.now.timeIntervalSince1970) \(event)\n"
        queue.async {
            // Preserve a small history for device testing without a live debugger.
            let url = URL.cachesDirectory.appending(path: "MyMac-unlock.log")
            let previous = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            let tail = previous.split(separator: "\n").suffix(95).map { $0 + "\n" }.joined()
            try? Data((tail + entry).utf8).write(to: url, options: [.atomic, .completeFileProtection])
        }
        #endif
    }

    #if DEBUG && os(iOS)
    private static let queue = DispatchQueue(label: "remote.unlock.diagnostics", qos: .utility)
    #endif
}
