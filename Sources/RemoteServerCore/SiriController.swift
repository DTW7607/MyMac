import AppKit
import ApplicationServices
import RemoteProtocol

/// Only use the system's Type to Siri field and its own response cards.
/// Executed serially on MacControl.siriWork. No clipboard, screen capture or key events.
enum SiriController {
    private static let unavailable = MacResult(.failed, "Enable Siri and Type to Siri on your Mac.")
    private static let locked = MacResult(.denied, "Unlock your Mac to use Siri.")
    private static let noReply = MacResult(.unknown, "No readable reply from Siri. Check your Mac before sending again.")

    private static let launcher = URL(fileURLWithPath: "/System/Applications/Siri.app")

    // Confined to siriWork. Never toggle an unrelated or manually opened window,
    // or dismiss a local draft. Siri's focused window implements AXRaise only.
    final class Presentation {
        var owned: (session: UUID, window: AXUIElement)?

        func dismiss(_ session: UUID) {
            guard let owned, owned.session == session else { return }
            self.owned = nil
            guard MacHardware.screenStatus().locked == false, let panel = Panel(),
                  let field = panel.field, attribute(field, kAXValueAttribute) as? String == "",
                  let window = panel.window, CFEqual(window, owned.window) else { return }
            if let button = panel.closeButton,
               AXUIElementPerformAction(button, kAXPressAction as CFString) == .success {
                // Some versions dismiss just the card, leaving Type to Siri open.
                Thread.sleep(forTimeInterval: 0.45)
                guard let current = panel.window, CFEqual(current, window),
                      let field = panel.field, attribute(field, kAXValueAttribute) as? String == "",
                      MacHardware.screenStatus().locked == false else { return }
            }
            NSWorkspace.shared.open(launcher)
        }
    }

    static func perform(_ action: MacAction, session: UUID, presentation: Presentation,
                        allowed: () -> Bool) -> MacResult {
        guard allowed() else { return .unauthorized }
        guard MacHardware.screenStatus().locked == false else { return locked }
        guard KeyInjector.isTrusted else { return MacResult(.denied, "Allow Accessibility on the Mac.") }
        let deadline = ContinuousClock.now + .seconds(30)
        let active = Panel()
        if let field = active?.field, attribute(field, kAXValueAttribute) as? String != "" {
            return MacResult(.failed, "Clear the Siri input on your Mac first.")
        }
        let panel: Panel
        if let active, action == .openSiri || active.cards.isEmpty || presentation.owned?.session != session {
            panel = active
        } else {
            // After an answer the launcher may toggle the old panel closed.
            // Only retry opening the UI, never setting or confirming the prompt.
            guard let opened = openPanel(allowed: allowed) else { return unavailable }
            panel = opened
            if let window = opened.window { presentation.owned = (session, window) }
        }
        guard case .askSiri(let text) = action else { return MacResult() }
        let previous = panel.cards
        guard allowed(), MacHardware.screenStatus().locked == false else { return .unauthorized }
        guard let field = panel.field, attribute(field, kAXValueAttribute) as? String == "" else {
            return MacResult(.failed, "Clear the Siri input on your Mac first.")
        }
        guard AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, text as CFString) == .success,
              let current = panel.field, CFEqual(field, current),
              attribute(current, kAXValueAttribute) as? String == text else { return unavailable }
        guard allowed(), MacHardware.screenStatus().locked == false else { return .unauthorized }
        guard AXUIElementPerformAction(current, kAXConfirmAction as CFString) == .success else { return noReply }

        var response = Response()
        var missing = 0
        repeat {
            Thread.sleep(forTimeInterval: 0.2)
            guard allowed() else { return .unauthorized }
            guard MacHardware.screenStatus().locked == false else { return locked }
            let cards = panel.cards
            // A provider can replace the initial AXWindow when it renders
            // its card. Follow that change only during our submitted request.
            if presentation.owned?.session == session, let window = panel.window,
               cards.contains(where: { card in
                   !previous.contains { $0.id == card.id && $0.lines == card.lines }
               }) {
                presentation.owned = (session, window)
            }
            missing = panel.view == nil ? missing + 1 : 0
            if missing >= 6 {
                guard allowed(), MacHardware.screenStatus().locked == false else { return .unauthorized }
                if presentation.owned?.session == session { presentation.owned = nil }
                return response.panelClosed()
            }
            let answer = newAnswer(in: cards, previous: previous, prompt: text)
            if let final = response.observe(answer, now: .now) {
                guard allowed(), MacHardware.screenStatus().locked == false else { return .unauthorized }
                return reply(final)
            }
        } while ContinuousClock.now < deadline
        return noReply
    }

    struct Response {
        private var latest: String?
        private var lastReadable: String?
        private var changed = ContinuousClock.now

        mutating func observe(_ value: String?, now: ContinuousClock.Instant) -> String? {
            if let value { lastReadable = value }
            if value != latest {
                latest = value
                changed = now
            }
            return now - changed >= .milliseconds(1300) ? latest : nil
        }

        // Called only after AXConfirm succeeded. Commands that switch apps
        // often have no answer card. Submission does not prove completion.
        func panelClosed() -> MacResult {
            lastReadable.map(SiriController.reply) ?? MacResult(.sent)
        }
    }

    static func isProgress(_ line: String) -> Bool {
        let text = line.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation }
        if ["正在思考", "思考中", "正在处理", "请稍候", "稍等一下", "thinking", "workingonit",
            "onemoment", "justasecond", "processing"].contains(text) { return true }
        return ((text.hasPrefix("正在通过") || text.hasPrefix("正在使用") || text.hasPrefix("正透過"))
                && (text.hasSuffix("处理") || text.hasSuffix("處理") || text.hasSuffix("处理请求")))
            || (text.count < 60 && ["workingwith", "processingwith", "usingqwen", "usingchatgpt"]
                .contains(where: { text.hasPrefix($0) }))
    }

    private static func openPanel(allowed: () -> Bool) -> Panel? {
        for attempt in 0..<2 {
            guard allowed(), MacHardware.screenStatus().locked == false,
                  NSWorkspace.shared.open(launcher) else { return nil }
            let until = ContinuousClock.now + .milliseconds(attempt == 0 ? 2200 : 2000)
            Thread.sleep(forTimeInterval: 0.4)
            repeat {
                // Capture the launched window even on a fast phone dismissal.
                // The queued close can then identify it without another launch.
                guard MacHardware.screenStatus().locked == false else { return nil }
                if let panel = Panel() { return panel }
                Thread.sleep(forTimeInterval: 0.1)
            } while ContinuousClock.now < until
        }
        return nil
    }

    struct Card {
        let id: String
        let lines: [String]
    }

    // Some Siri versions update the existing dialog in place instead of
    // assigning a new identifier. Never return unchanged content.
    static func newAnswer(in cards: [Card], previous: [Card], prompt: String) -> String? {
        for card in cards.reversed() {
            let prior = previous.first { $0.id == card.id }?.lines ?? []
            let fresh = card.lines.filter { $0 != prompt && !prior.contains($0) && !isProgress($0) }
            if !fresh.isEmpty { return fresh.joined(separator: "\n") }
        }
        return nil
    }

    static func reply(_ text: String) -> MacResult {
        var result = MacResult()
        var prefix = text.prefix(2400)
        repeat {
            result.output = String(prefix)
            result.truncated = prefix.endIndex == text.endIndex ? nil : true
            if result.json.utf8.count <= 3000 { break }
            prefix = prefix.dropLast(max(1, prefix.count / 8))
        } while true
        return result
    }

    private struct Panel {
        let root: AXUIElement

        init?() {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.SiriNCService")
                .first(where: { $0.executableURL?.path ==
                    "/System/Library/CoreServices/Siri.app/Contents/XPCServices/SiriNCService.xpc/Contents/MacOS/SiriNCService" })
            else { return nil }
            root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.25)
            guard field != nil, view != nil else { return nil }
        }

        var field: AXUIElement? {
            guard let field = element(root, kAXFocusedUIElementAttribute),
                  attribute(field, kAXIdentifierAttribute) as? String == "TypeToSiriTextField",
                  attribute(field, kAXRoleAttribute) as? String == kAXTextFieldRole,
                  attribute(field, kAXFocusedAttribute) as? Bool == true else { return nil }
            return field
        }

        var window: AXUIElement? { element(root, kAXFocusedWindowAttribute) }

        var view: AXUIElement? {
            guard let window else { return nil }
            return children(window).first { attribute($0, kAXIdentifierAttribute) as? String == "SiriView" }
        }

        // The window itself lacks AXCloseButton. Siri's chrome can supply
        // a separate xmark, especially after a provider has returned a card.
        var closeButton: AXUIElement? {
            guard let view else { return nil }
            var budget = 100
            func find(_ node: AXUIElement, depth: Int) -> AXUIElement? {
                guard depth < 10, budget > 0 else { return nil }
                budget -= 1
                if attribute(node, kAXRoleAttribute) as? String == kAXButtonRole {
                    return attribute(node, kAXIdentifierAttribute) as? String == "xmark" ? node : nil
                }
                for child in children(node) {
                    if let result = find(child, depth: depth + 1) { return result }
                }
                return nil
            }
            return find(view, depth: 0)
        }

        var cards: [Card] {
            guard let view else { return [] }
            var budget = 200
            return children(view).prefix(40).compactMap { child in
                guard let id = attribute(child, kAXIdentifierAttribute) as? String,
                      id.hasPrefix("SiriSmartDialog - ") else { return nil }
                var lines: [String] = []
                collect(child, depth: 0, budget: &budget, lines: &lines)
                return Card(id: id, lines: lines)
            }
        }
    }

    private static func collect(_ node: AXUIElement, depth: Int, budget: inout Int, lines: inout [String]) {
        guard depth < 22, budget > 0 else { return }
        budget -= 1
        let role = attribute(node, kAXRoleAttribute) as? String
        if role == kAXStaticTextRole {
            let raw = attribute(node, kAXValueAttribute) as? String ?? attribute(node, kAXDescriptionAttribute) as? String
            if let line = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty, line != lines.last {
                lines.append(line)
            }
        } else if role != kAXButtonRole && role != kAXTextFieldRole {
            for child in children(node) where budget > 0 {
                collect(child, depth: depth + 1, budget: &budget, lines: &lines)
            }
        }
    }

    private static func children(_ node: AXUIElement) -> [AXUIElement] {
        attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func element(_ node: AXUIElement, _ key: String) -> AXUIElement? {
        guard let value = attribute(node, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func attribute(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, key as CFString, &value) == .success else { return nil }
        return value
    }
}
