import AppKit
import ApplicationServices
import RemoteProtocol

/// For a visible, saved network, submit the same menu selection as the user.
/// nil means no network row was pressed. Never fall back after an AXPress.
enum WiFiMenu {
    private static func attribute(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, key as CFString, &result) == .success else { return nil }
        return result
    }

    private static func children(_ item: AXUIElement, key: String = kAXChildrenAttribute) -> [AXUIElement] {
        attribute(item, key) as? [AXUIElement] ?? []
    }

    private static func role(_ item: AXUIElement) -> String? {
        attribute(item, kAXRoleAttribute) as? String
    }

    private static func identifier(_ item: AXUIElement) -> String? {
        attribute(item, kAXIdentifierAttribute) as? String
    }

    private static func button(_ item: AXUIElement, depth: Int = 0) -> AXUIElement? {
        if role(item) == kAXMenuBarItemRole && identifier(item) == "com.apple.menuextra.wifi" { return item }
        guard depth < 4, depth == 0 || role(item) == kAXGroupRole else { return nil }
        for child in children(item) {
            if let found = button(child, depth: depth + 1) { return found }
        }
        return nil
    }

    private static func systemApp(_ id: String) -> AXUIElement? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .first(where: { $0.bundleURL?.path.hasPrefix("/System/Library/CoreServices/") == true }) else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.2)
        return element
    }

    private static func panel(_ center: AXUIElement) -> AXUIElement? {
        for window in children(center, key: kAXWindowsAttribute) {
            for group in children(window) where role(group) == kAXGroupRole {
                let items = children(group)
                if items.contains(where: { identifier($0) == "wifi-header" }) {
                    return items.first(where: { role($0) == kAXScrollAreaRole })
                }
            }
        }
        return nil
    }

    private static let knownHeadings: Set<String> = {
        let bundle = Bundle(path: "/System/Library/CoreServices/ControlCenter.app")
        return ["Known Networks", "已知网络", "已知網路",
                bundle?.localizedString(forKey: "Known Networks", value: nil, table: "WiFi") ?? "Known Networks"]
    }()

    static func submitKnown(_ name: String, allowed: () -> Bool) -> MacResult? {
        guard KeyInjector.isTrusted, MacHardware.screenStatus().locked == false,
              let agent = systemApp("com.apple.MenuBarAgent") ?? systemApp("com.apple.controlcenter"),
              let center = systemApp("com.apple.controlcenter"),
              let menu = attribute(agent, kAXExtrasMenuBarAttribute),
              CFGetTypeID(menu) == AXUIElementGetTypeID(), let icon = button(menu as! AXUIElement) else { return nil }
        let opened = children(center, key: kAXWindowsAttribute).isEmpty
        guard allowed() else { return .unauthorized }
        if opened, AXUIElementPerformAction(icon, kAXPressAction as CFString) != .success { return nil }
        var submitted = false
        defer {
            if opened, !submitted, panel(center) != nil {
                AXUIElementPerformAction(icon, kAXPressAction as CFString)
            }
        }
        let target = Data(("wifi-network-" + name).utf8)
        let end = ContinuousClock.now + .milliseconds(1700)
        repeat {
            guard allowed(), MacHardware.screenStatus().locked == false else { return .unauthorized }
            if let list = panel(center) {
                var known = false
                for row in children(list) {
                    if role(row) == "AXHeading" {
                        known = knownHeadings.contains(attribute(row, kAXDescriptionAttribute) as? String ?? "")
                    } else if known, role(row) == kAXCheckBoxRole, let id = identifier(row),
                              Data(id.utf8) == target {
                        guard let selected = attribute(row, kAXValueAttribute) as? NSNumber else { return nil }
                        if selected.boolValue { return MacResult() }
                        guard allowed() else { return .unauthorized }
                        let status = AXUIElementPerformAction(row, kAXPressAction as CFString)
                        submitted = true
                        return status == .success ? MacResult(.sent) : MacResult(.unknown, "Check Wi-Fi on your Mac.")
                    }
                }
            } else if !opened { return nil }
            Thread.sleep(forTimeInterval: 0.1)
        } while ContinuousClock.now < end
        return nil
    }
}
