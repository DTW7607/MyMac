import Foundation

/// Only use this for app-defined messages. Device names, SSIDs, user text and
/// script output are always rendered verbatim.
func localizedMessage(_ message: String) -> String {
    if message.hasPrefix("Operation exited with status "),
       let code = Int(message.dropFirst("Operation exited with status ".count).dropLast()) {
        return String(localized: "Operation exited with status \(code).")
    }
    return NSLocalizedString(message, comment: "Remote control status or error")
}
