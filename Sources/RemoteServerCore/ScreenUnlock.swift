import AppKit
import ApplicationServices
import IOKit.pwr_mgt
import RemoteProtocol
import RemoteSecurity

extension MacControl {
    // Keep the existing Keychain slot so disabling also clears older installations.
    private static let unlockSetting = "screen-unlock.owner"
    private static let pairedDevices = Data("paired-devices-v1".utf8)
    private static let unlockSecret = "screen-unlock.local"

    func unlockEnabled() throws -> Bool {
        guard let raw = try vault.load(Self.unlockSetting) else { return false }
        if raw == Self.pairedDevices { return true }
        // A previously enrolled phone UUID means setup was completed on this Mac.
        guard let id = UUID(uuidString: String(decoding: raw, as: UTF8.self)),
              raw == Data(id.uuidString.utf8) else { throw SecureWireError.malformed }
        return true
    }

    public func remoteUnlockEnabled() async throws -> Bool {
        try await withCheckedThrowingContinuation { continuation in
            work.async { continuation.resume(with: Result { try self.unlockEnabled() }) }
        }
    }

    /// The setting is committed only after the credential has been saved.
    public func configureUnlock(password: String?) async throws {
        try await withCheckedThrowingContinuation { continuation in
            work.async {
                continuation.resume(with: Result {
                    if let password {
                        guard !password.isEmpty, !password.contains("\0"),
                              MacHardware.screenStatus().locked == false else { throw SecureWireError.malformed }
                    }
                    try self.clearUnlock()
                    if let password {
                        try self.vault.save(Data(password.utf8), account: Self.unlockSecret)
                        do {
                            try self.vault.save(Self.pairedDevices, account: Self.unlockSetting)
                        } catch {
                            try? self.vault.delete(Self.unlockSecret)
                            throw error
                        }
                    }
                })
            }
        }
    }

    private func clearUnlock() throws {
        try vault.delete(Self.unlockSetting)
        try vault.delete(Self.unlockSecret)
    }

    func revokeUnlock(completion: @escaping @Sendable (Result<Void, Error>) -> Void) {
        work.async { completion(Result { try self.clearUnlock() }) }
    }

    func unlock(owner: UUID?, allowed: () -> Bool) throws -> MacResult {
        let log = RemoteLog(category: "screen-control")
        var stage = "authorization"
        defer { log.info("Unlock finished stage=" + stage) }
        guard owner != nil, allowed(), try unlockEnabled() else { return .unauthorized }
        stage = "console"
        guard MacHardware.screenStatus().locked == true else { return MacResult(.failed, "Mac is not locked.") }
        stage = "accessibility"
        guard KeyInjector.isTrusted else { return MacResult(.denied, "Allow Accessibility on the Mac.") }
        let failure = MacResult(.failed, "The secure login field changed. Sign in on your Mac.")
        let missing = MacResult(.failed, "Set up Remote Unlock again in MyMac on your Mac.")
        stage = "cooldown"
        guard nextUnlock <= .now else { return MacResult(.denied, "Please wait before trying again.") }
        nextUnlock = .now + .seconds(10)
        var assertion = IOPMAssertionID(0)
        IOPMAssertionDeclareUserActivity("MyMac" as CFString, kIOPMUserActiveLocal, &assertion)
        defer { if assertion != 0 { IOPMAssertionRelease(assertion) } }

        // BLEUnlock's wake sequence. Escape only dismisses an active
        // screen saver. Credentials stay scoped to the verified login process.
        stage = "wake"
        guard let source = CGEventSource(stateID: .hidSystemState),
              Self.isLockedConsole(CGSessionCopyCurrentDictionary() as? [String: Any], user: getuid())
        else { return failure }
        if screenSaverActive && allowed() {
            for pressed in [true, false] {
                CGEvent(keyboardEventSource: source, virtualKey: 0x35, keyDown: pressed)?.post(tap: .cghidEventTap)
            }
        }
        Thread.sleep(forTimeInterval: 0.5)
        stage = "secure-focus"
        // Wait for the local account's login UI. Never type into the global
        // event stream, the app behind the lock screen, or an arbitrary field.
        let deadline = ContinuousClock.now + .seconds(4)
        var candidate: LoginTarget?
        var target: LoginTarget?
        repeat {
            guard allowed() else { return .unauthorized }
            let state = MacHardware.screenStatus()
            if state.locked == false { stage = "already-unlocked"; return MacResult() }
            // The system-wide focus may still point at the app behind the
            // lock screen while loginwindow is completing its wake animation.
            let current = state.displayOn == false ? nil : Self.loginTarget()
            if let current, current == candidate {
                target = current
                break
            }
            candidate = current
            Thread.sleep(forTimeInterval: 0.15)
        } while ContinuousClock.now < deadline

        guard let target else {
            let state = MacHardware.screenStatus()
            if state.locked == false { stage = "already-unlocked"; return MacResult() }
            if state.displayOn == false { return MacResult(.failed, "The Mac display did not wake.") }
            return MacResult(.failed, "No focused password field. Show the login screen for this user on your Mac.")
        }
        stage = "local-setting"
        guard allowed(), try unlockEnabled() else { return .unauthorized }
        guard var data = try vault.load(Self.unlockSecret) else { return missing }
        defer { data.resetBytes(in: 0..<data.count) }
        guard let password = String(data: data, encoding: .utf8), !password.isEmpty else { return missing }
        var units = Array(password.utf16)
        defer { _ = units.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) } }
        stage = "secure-input"
        var start = 0
        while start < units.count {
            var length = min(20, units.count - start)
            if (0xD800...0xDBFF).contains(units[start + length - 1]) { length -= 1 }
            guard allowed(), Self.loginTarget() == target,
                  let down = CGEvent(keyboardEventSource: source, virtualKey: 49, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 49, keyDown: false) else { return failure }
            units.withUnsafeBufferPointer { buffer in
                down.keyboardSetUnicodeString(stringLength: length,
                                               unicodeString: buffer.baseAddress!.advanced(by: start))
            }
            down.flags = []
            up.flags = []
            down.postToPid(target.pid)
            up.postToPid(target.pid)
            start += length
        }
        guard allowed(), Self.loginTarget() == target else { return failure }
        // BLEUnlock uses the Enter key (52) after its UTF-16 batches.
        stage = "submit"
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: 52, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 52, keyDown: false) else { return failure }
        down.flags = []
        up.flags = []
        down.postToPid(target.pid)
        up.postToPid(target.pid)
        stage = "confirmation"
        // Confirmation only. Do not resubmit while macOS changes sessions.
        for _ in 0..<40 {
            Thread.sleep(forTimeInterval: 0.1)
            if MacHardware.screenStatus().locked == false { stage = "confirmed"; return MacResult() }
        }
        return MacResult(.unknown, "Mac still appears locked after submission. Check the login screen before trying again.")
    }

    private struct LoginTarget: Equatable {
        let pid: pid_t
        let field: AXUIElement
        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.pid == rhs.pid && CFEqual(lhs.field, rhs.field)
        }
    }

    static func isLockedConsole(_ session: [String: Any]?, user: uid_t) -> Bool {
        guard let session else { return false }
        return MacHardware.isLocked(session) == true &&
            session[kCGSessionOnConsoleKey as String] as? Bool == true &&
            session[kCGSessionUserIDKey as String] as? UInt32 == user
    }

    private static func loginTarget() -> LoginTarget? {
        guard isLockedConsole(CGSessionCopyCurrentDictionary() as? [String: Any], user: getuid()) else { return nil }
        let executable = "/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow"
        // The application can expose its focused field before the system-wide
        // AX root switches. Both paths require the same verified process.
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.loginwindow")
            where app.executableURL?.path == executable {
            let root = AXUIElementCreateApplication(app.processIdentifier)
            if let match = focusedLogin(in: root, executable: executable), match.pid == app.processIdentifier {
                return match
            }
            // The login panel can report its window but no application-level
            // focused element. Accept only a positively focused secure field.
            if let window = element(root, kAXFocusedWindowAttribute) {
                var remaining = 64
                if let match = secureField(window, pid: app.processIdentifier, budget: &remaining, depth: 0) {
                    return match
                }
            }
        }
        return focusedLogin(in: AXUIElementCreateSystemWide(), executable: executable)
    }

    private static func element(_ root: AXUIElement, _ key: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, key as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func secureField(_ element: AXUIElement, pid: pid_t, budget: inout Int, depth: Int) -> LoginTarget? {
        guard depth < 10, budget > 0 else { return nil }
        budget -= 1
        var owner: pid_t = 0
        guard AXUIElementGetPid(element, &owner) == .success, owner == pid else { return nil }
        var role: CFTypeRef?
        var focused: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &role) == .success,
           role as? String == kAXSecureTextFieldSubrole as String,
           AXUIElementCopyAttributeValue(element, kAXFocusedAttribute as CFString, &focused) == .success,
           focused as? Bool == true {
            return LoginTarget(pid: pid, field: element)
        }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
              let children = value as? [AXUIElement] else { return nil }
        for child in children where budget > 0 {
            if let field = secureField(child, pid: pid, budget: &budget, depth: depth + 1) { return field }
        }
        return nil
    }

    private static func focusedLogin(in root: AXUIElement, executable: String) -> LoginTarget? {
        AXUIElementSetMessagingTimeout(root, 0.2)
        guard let field = element(root, kAXFocusedUIElementAttribute) else { return nil }
        var pid: pid_t = 0
        var role: CFTypeRef?
        guard AXUIElementGetPid(field, &pid) == .success, pid > 0,
              NSRunningApplication(processIdentifier: pid)?.executableURL?.path == executable,
              AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &role) == .success,
              role as? String == kAXSecureTextFieldSubrole as String else { return nil }
        return LoginTarget(pid: pid, field: field)
    }
}
