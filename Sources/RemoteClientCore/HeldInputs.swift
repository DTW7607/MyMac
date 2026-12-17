import RemoteProtocol

/// Release only this phone's outstanding presses when the interface goes away.
struct HeldInputs {
    private var keys = Set<Command>()
    private var buttons = Set<MouseButton>()

    mutating func record(_ message: SecureMessage) {
        switch message {
        case .key(let key):
            if key.isDown { keys.insert(key.command) } else { keys.remove(key.command) }
        case .pointer(.button(let button, let down)):
            if down { buttons.insert(button) } else { buttons.remove(button) }
        default: break
        }
    }

    mutating func releaseAll() -> [SecureMessage] {
        defer { self = Self() }
        let releases = keys.map { SecureMessage.key(KeyEvent(command: $0, isDown: false)) }
        return releases + buttons.map { SecureMessage.pointer(.button($0, isDown: false)) }
    }
}
