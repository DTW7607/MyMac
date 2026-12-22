import CoreWLAN
import Foundation
import RemoteProtocol

/// Sharing discovers Continuity devices even before they advertise a Wi-Fi
/// network. Use a short-lived session per scan/join, confined to MacControl.work.
/// Delegate and completion callbacks may arrive on arbitrary system queues.
final class InstantHotspot: NSObject {
    private static let sessionType: NSObject.Type? = {
        guard dlopen("/System/Library/PrivateFrameworks/Sharing.framework/Sharing", RTLD_LAZY) != nil,
              let type = NSClassFromString("SFRemoteHotspotSession") as? NSObject.Type,
              ["startBrowsing", "stopBrowsing", "setDelegate:",
               "enableRemoteHotspotForDevice:withCompletionHandler:"].allSatisfy({
                  type.instancesRespond(to: NSSelectorFromString($0))
              }) else { return nil }
        return type
    }()

    private let session: NSObject
    private let condition = NSCondition()
    private var found: [(String, NSObject)] = []
    private var reply: NSObject?
    private var finished = false

    static func browse() -> InstantHotspot? {
        guard let type = sessionType else { return nil }
        return InstantHotspot(session: type.init())
    }

    init(session: NSObject) {
        self.session = session
        super.init()
        _ = session.perform(NSSelectorFromString("setDelegate:"), with: self)
        _ = session.perform(NSSelectorFromString("startBrowsing"))
    }

    func stop() {
        _ = session.perform(NSSelectorFromString("stopBrowsing"))
        _ = session.perform(NSSelectorFromString("setDelegate:"), with: nil)
    }

    @objc(session:updatedFoundDevices:)
    private func update(_ sender: NSObject, devices: AnyObject) {
        guard sender === session, let list = devices as? [NSObject] else { return }
        let matches: [(String, NSObject)] = list.compactMap { device in
            guard let name = Self.string(device, "deviceName"),
                  (try? MacAction.joinHotspot(name: name).validate()) != nil else { return nil }
            return (name, device)
        }
        condition.lock()
        found = matches
        condition.broadcast()
        condition.unlock()
    }

    private static func string(_ object: NSObject, _ key: String) -> String? {
        guard object.responds(to: NSSelectorFromString(key)) else { return nil }
        return object.value(forKey: key) as? String
    }

    private func devices(named target: Data? = nil) -> [(String, NSObject)] {
        condition.lock()
        defer { condition.unlock() }
        let end = Date().addingTimeInterval(target == nil ? 1.6 : 2.5)
        while true {
            let matching = target.map { name in found.filter { Data($0.0.utf8) == name } } ?? found
            if !matching.isEmpty { return matching }
            if !condition.wait(until: end) { return [] }
        }
    }

    func names() -> [String] {
        var seen = Set<Data>()
        return devices().map { $0.0 }.filter { seen.insert(Data($0.utf8)).inserted }
    }

    private func accept(_ info: NSObject?) {
        condition.lock()
        reply = info
        finished = true
        condition.signal()
        condition.unlock()
    }

    func activate(_ name: String, allowed: () -> Bool) -> NSObject? {
        let matches = devices(named: Data(name.utf8))
        guard matches.count == 1, let device = matches.first?.1, allowed() else { return nil }
        let completion: @convention(block) (AnyObject?, AnyObject?) -> Void = { [weak self] info, error in
            self?.accept(error == nil ? info as? NSObject : nil)
        }
        _ = session.perform(NSSelectorFromString("enableRemoteHotspotForDevice:withCompletionHandler:"),
                            with: device, with: completion as AnyObject)
        condition.lock()
        defer { condition.unlock() }
        let end = Date().addingTimeInterval(5)
        while !finished {
            if !condition.wait(until: end) { return nil }
        }
        return reply
    }

    static func join(_ name: String, allowed: () -> Bool) throws -> MacResult {
        let unavailable = MacResult(.failed, "Personal Hotspot is unavailable.")
        guard let card = CWWiFiClient.shared().interface(), card.powerOn(),
              let browser = browse() else { return unavailable }
        defer { browser.stop() }
        let target = Data(name.utf8)
        guard let info = browser.activate(name, allowed: allowed),
              let type = NSClassFromString("SFRemoteHotspotInfo"), info.isKind(of: type),
              let ssid = string(info, "name"), Data(ssid.utf8) == target,
              let password = string(info, "password"), !password.isEmpty else { return unavailable }

        // Wait for the requested phone to start advertising. A scan is not
        // a join. Submit one secured association only, never an open namesake.
        for attempt in 0..<3 {
            guard allowed() else { return .unauthorized }
            let networks = try card.scanForNetworks(withSSID: target)
            if let network = networks.filter({ $0.ssidData == target && !$0.supportsSecurity(.none) })
                .max(by: { $0.rssiValue < $1.rssiValue }) {
                guard allowed() else { return .unauthorized }
                try card.associate(to: network, password: password)
                return MacHardware.confirmJoin(target: target, allowed: allowed, associated: {
                    MacHardware.associated(card, target: target, secured: true)
                }, snapshot: MacHardware.read)
            }
            if attempt < 2 { Thread.sleep(forTimeInterval: 0.4) }
        }
        return unavailable
    }
}
