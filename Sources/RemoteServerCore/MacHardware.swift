import AudioToolbox
import CoreAudio
import CoreGraphics
import CoreWLAN
import Foundation
import IOKit.ps
import Network
import RemoteProtocol
import SystemConfiguration

enum MacHardware {
    static var computerName: String? { SCDynamicStoreCopyComputerName(nil, nil) as String? }

    /// A sample is an absolute target. Never queue relative keystrokes based
    /// on a previous sample or wait for an asynchronous audio readback here.
    @discardableResult static func preview(_ channel: SliderChannel, percent: Int) -> Int? {
        guard (0...100).contains(percent) else { return nil }
        switch channel {
        case .volume: return audio(percent, preview: true)
        case .brightness: return DisplayBrightness.set(percent)
        }
    }

    static func screenStatus() -> ScreenStatus {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        var displays = [CGDirectDisplayID](repeating: 0, count: 64)
        var count: UInt32 = 0
        let status = CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count)
        let awake = status == .success && count > 0
            ? displays.prefix(Int(count)).contains { CGDisplayIsAsleep($0) == 0 } : nil
        return ScreenStatus(locked: isLocked(session), displayOn: awake)
    }

    static func isLocked(_ session: [String: Any]?) -> Bool? {
        guard let session else { return nil }
        if let locked = session["CGSSessionScreenIsLocked"] as? Bool { return locked }
        // WindowServer omits the lock key on an unlocked console.
        guard session[kCGSessionOnConsoleKey as String] as? Bool == true,
              session[kCGSessionLoginDoneKey as String] as? Bool == true else { return nil }
        return false
    }

    static func read() -> MacSnapshot {
        var value = MacSnapshot()
        if let wifi = CWWiFiClient.shared().interface() {
            value.wifi = wifi.powerOn()
            value.ssid = wifi.ssid()
        }
        value.volume = audio(nil)
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return value }
        value.power = .desktop
        for source in sources {
            guard let item = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  item[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            value.power = .unknown
            guard let capacity = item[kIOPSCurrentCapacityKey] as? Int,
                  let maxCapacity = item[kIOPSMaxCapacityKey] as? Int, maxCapacity > 0 else { continue }
            value.battery = min(100, max(0, capacity * 100 / maxCapacity))
            if item[kIOPSIsChargingKey] as? Bool == true { value.power = .charging }
            else if item[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue { value.power = .battery }
            else { value.power = capacity >= maxCapacity ? .full : .pluggedIn }
            break
        }
        return value
    }

    static func detail(_ field: MacDetail) -> MacResult {
        let display = CGMainDisplayID()
        let value: String?
        switch field {
        case .name: value = computerName
        case .hostName: value = ProcessInfo.processInfo.hostName
        case .model: value = systemString("hw.model")
        case .systemVersion:
            let version = ProcessInfo.processInfo.operatingSystemVersion
            value = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        case .build: value = systemString("kern.osversion")
        case .screenWidth, .screenHeight:
            let bounds = CGDisplayBounds(display)
            let length = field == .screenWidth ? bounds.width : bounds.height
            value = length > 0 ? String(Int(length)) : nil
        case .brightness: value = DisplayBrightness.read().map(String.init)
        case .appearance: value = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" ? "Dark" : "Light"
        case .muted: value = defaultOutput().flatMap { muteState($0) }.map(String.init)
        }
        guard let value, !value.isEmpty else { return MacResult(.failed, "Mac detail unavailable.") }
        var result = MacResult()
        result.output = value
        return result
    }

    private static func systemString(_ key: String) -> String? {
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, (2...256).contains(size) else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(key, &bytes, &size, nil, 0) == 0 else { return nil }
        return String(bytes: bytes.prefix { $0 != 0 }, encoding: .utf8)
    }

    private static func defaultOutput() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID()
        var size = UInt32(MemoryLayout.size(ofValue: device))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                         &size, &device) == noErr, device != kAudioObjectUnknown else { return nil }
        return device
    }

    private static var muteAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func muteState(_ device: AudioDeviceID) -> Bool? {
        var address = muteAddress
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: muted))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted) == noErr else { return nil }
        return muted != 0
    }

    // Mute is independent of the volume scalar. Never toggle it or write it
    // on a read, a zero target, or an output without a mute control.
    static func unmuteIfNeeded(percent: Int, muted: () -> Bool?, clear: () -> Bool) -> Bool {
        guard percent > 0 else { return true }
        guard let muted = muted() else { return false }
        return !muted || clear()
    }

    private static func unmute(_ device: AudioDeviceID, percent: Int, preview: Bool) -> Bool {
        var address = muteAddress
        guard AudioObjectHasProperty(device, &address) else { return true }
        return unmuteIfNeeded(percent: percent, muted: { muteState(device) }) {
            var writable: DarwinBoolean = false
            var off: UInt32 = 0
            let size = UInt32(MemoryLayout.size(ofValue: off))
            guard AudioObjectIsPropertySettable(device, &address, &writable) == noErr,
                  writable.boolValue, defaultOutput() == device,
                  AudioObjectSetPropertyData(device, &address, 0, nil, size, &off) == noErr else { return false }
            if preview { return true }
            for _ in 0..<4 {
                if muteState(device) == false { return true }
                Thread.sleep(forTimeInterval: 0.005)
            }
            return muteState(device) == false
        }
    }

    static func audio(_ percent: Int?, preview: Bool = false) -> Int? {
        guard let device = defaultOutput() else { return nil }
        var address = muteAddress
        for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyVolumeScalar] {
            address.mSelector = selector
            guard AudioObjectHasProperty(device, &address) else { continue }
            var level: Float32 = 0
            var size = UInt32(MemoryLayout.size(ofValue: level))
            if let percent {
                var writable: DarwinBoolean = false
                guard AudioObjectIsPropertySettable(device, &address, &writable) == noErr,
                      writable.boolValue else { continue }
                guard (0...100).contains(percent), defaultOutput() == device else { return nil }
                // A stale read may already equal the target during a reversal.
                // Always submit the absolute level to supersede any pending write.
                level = Float32(percent) / 100
                guard AudioObjectSetPropertyData(device, &address, 0, nil, size, &level) == noErr else { return nil }
                guard unmute(device, percent: percent, preview: preview) else { return nil }
                if preview { return percent }
                waitForLevel(level, device: device, address: address, attempts: 4)
            }
            if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &level) == noErr,
               level.isFinite, (0...1).contains(level) { return Int((level * 100).rounded()) }
        }
        return nil
    }

    private static func waitForLevel(_ expected: Float32, device: AudioDeviceID,
                                     address: AudioObjectPropertyAddress, attempts: Int) {
        var property = address
        var actual: Float32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: actual))
        for _ in 0..<attempts {
            if AudioObjectGetPropertyData(device, &property, 0, nil, &size, &actual) == noErr,
               abs(actual - expected) < 0.005 { break }
            Thread.sleep(forTimeInterval: 0.005)
        }
    }

    static func lock() -> MacResult {
        guard KeyInjector.isTrusted else { return MacResult(.denied, "Allow Accessibility on the Mac.") }
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 12, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: 12, keyDown: false)
        else { return MacResult(.failed, "Could not create lock events.") }
        down.flags = [.maskControl, .maskCommand]
        up.flags = down.flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return MacResult(.sent, "Lock request sent.")
    }

    static func wifi(_ target: Bool?) throws -> MacResult {
        guard let card = CWWiFiClient.shared().interface() else { return noInterface }
        return try changeWiFi(target, current: card.powerOn(), setPower: card.setPower, snapshot: read)
    }

    static func changeWiFi(_ target: Bool?, current: Bool, setPower: (Bool) throws -> Void,
                           snapshot: () -> MacSnapshot) rethrows -> MacResult {
        let enabled = target ?? !current
        if current != enabled { try setPower(enabled) }
        let state = snapshot()
        return state.wifi == enabled ? MacResult(snapshot: state) : MacResult(.unknown, "Check Wi-Fi power.")
    }

    private static let noInterface = MacResult(.failed, "No Wi-Fi interface.")
    private static let unavailable = MacResult(.failed, "Turn on Wi-Fi and allow Location on the Mac.")

    private static func savedProfiles(_ card: CWInterface) -> [Data: [CWNetworkProfile]] {
        let profiles = card.configuration()?.networkProfiles.array as? [CWNetworkProfile] ?? []
        return Dictionary(grouping: profiles.filter { $0.ssidData != nil }, by: { $0.ssidData! })
    }

    private static func matches(_ network: CWNetwork, _ profile: CWNetworkProfile) -> Bool {
        guard profile.security != .unknown,
              (profile.security == .none) == network.supportsSecurity(.none) else { return false }
        if network.supportsSecurity(profile.security) { return true }
        switch profile.security {
        case .wpaPersonalMixed, .wpa3Transition:
            return network.supportsSecurity(.wpa2Personal) || network.supportsSecurity(.wpa3Personal)
        default: return false
        }
    }

    private static func security(_ network: CWNetwork) -> String {
        if network.supportsSecurity(.none) { return "open" }
        if network.supportsSecurity(.wpa3Personal) { return "WPA3" }
        if network.supportsSecurity(.wpa2Personal) { return "WPA2" }
        if network.supportsSecurity(.enterprise) || network.supportsSecurity(.wpa2Enterprise)
            || network.supportsSecurity(.wpa3Enterprise) { return "Enterprise" }
        return "secured"
    }

    // CoreWLAN does not expose this hint on every OS. Never infer it from a device name.
    static func isPersonalHotspot(_ profile: NSObject) -> Bool {
        let key = "isPersonalHotspot"
        guard profile.responds(to: NSSelectorFromString(key)) else { return false }
        return (profile.value(forKey: key) as? NSNumber)?.boolValue == true
    }

    static func scan(includeKnown: Bool, onlyKnown: Bool = false, includeHotspots: Bool = false,
                     includeHotspotProfiles: Bool = false) throws -> MacResult {
        guard let card = CWWiFiClient.shared().interface(), card.powerOn() else { return unavailable }
        let browser = includeHotspots ? InstantHotspot.browse() : nil
        defer { browser?.stop() }
        let networks: Set<CWNetwork>
        do { networks = try card.scanForNetworks(withName: nil) }
        catch {
            guard let names = browser?.names(), !names.isEmpty else { throw error }
            var partial = MacResult(.completed, unavailable.reason)
            partial.networks = []
            partial.hotspots = Array(names.prefix(8))
            if names.count > 8 { partial.truncated = true }
            return partial
        }
        let saved = includeKnown ? savedProfiles(card) : [:]
        var strongest: [Data: NearbyNetwork] = [:]
        for network in networks {
            guard let ssid = network.ssid, !ssid.isEmpty, let data = network.ssidData,
                  data == Data(ssid.utf8) else { continue }
            let profiles = saved[data] ?? []
            let matching = profiles.filter { matches(network, $0) }
            let known = !matching.isEmpty
            let kind = security(network)
            // An open namesake must never hide a secured access point or saved profile.
            if kind == "open" && profiles.contains(where: { $0.security != .none }) { continue }
            if onlyKnown && !known { continue }
            let hotspot = includeHotspotProfiles && kind != "open" && matching.contains(where: isPersonalHotspot)
            let candidate = NearbyNetwork(ssid: ssid, rssi: network.rssiValue, security: kind,
                                          known: known ? true : nil, personalHotspot: hotspot ? true : nil)
            if let old = strongest[data] {
                func rank(_ item: NearbyNetwork) -> (Int, Int, Int) {
                    (item.security == "open" ? 0 : 1, item.known == true ? 1 : 0, item.rssi)
                }
                if rank(old) >= rank(candidate) { continue }
            }
            strongest[data] = candidate
        }
        var result = MacResult()
        if let browser {
            let names = browser.names()
            result.hotspots = Array(names.prefix(8))
            if names.count > 8 { result.truncated = true }
        }
        if !networks.isEmpty && networks.allSatisfy({ $0.ssid == nil }) {
            if result.hotspots?.isEmpty != false { return unavailable }
            result.reason = unavailable.reason
        }
        result.networks = []
        for item in strongest.values.sorted(by: { $0.rssi > $1.rssi }) {
            result.networks?.append(item)
            if result.json.utf8.count > 2800 {
                result.networks?.removeLast()
                result.truncated = true
                break
            }
        }
        return result
    }

    static func details(_ ssid: String, extended: Bool = false) throws -> MacResult {
        guard let card = CWWiFiClient.shared().interface(), card.powerOn() else { return unavailable }
        let target = Data(ssid.utf8)
        let active = card.ssidData() == target
        var info = NetworkDetails(ssid: ssid, connected: active)
        let channel: CWChannel?
        if active {
            channel = card.wlanChannel()
            let signal = card.rssiValue()
            if signal < 0 { info.rssi = signal }
            let rate = card.transmitRate()
            if rate.isFinite && rate >= 1 && rate < 100_000 { info.rateMbps = Int(rate.rounded()) }
            switch card.security() {
            case .none: info.security = "open"
            case .wpa2Personal: info.security = "WPA2"
            case .wpa3Personal, .wpa3Transition: info.security = "WPA3"
            case .enterprise, .wpa2Enterprise, .wpa3Enterprise: info.security = "Enterprise"
            case .unknown: break
            default: info.security = "secured"
            }
            if let device = card.interfaceName,
               let store = SCDynamicStoreCreate(nil, "MyMac" as CFString, nil, nil),
               let state = SCDynamicStoreCopyMultiple(store, nil,
                    ["State:/Network/Service/[^/]+/(IPv4|IPv6|DNS|Proxies)",
                     "Setup:/Network/Service/[^/]+/(IPv4|DNS|Proxies)"] as CFArray)
                    as? [String: [String: Any]] {
                addAddresses(to: &info, device: device, state: state, extended: extended)
            }
            if extended {
                if let device = card.interfaceName {
                    info.wifiAddress = linkAddress(device)
                    info.lowDataMode = constrainedWiFi(device)
                }
                switch card.activePHYMode().rawValue {
                case 1: info.wifiType = "802.11a"
                case 2: info.wifiType = "802.11b"
                case 3: info.wifiType = "802.11g"
                case 4: info.wifiType = "4 (802.11n)"
                case 5: info.wifiType = "5 (802.11ac)"
                case 6: info.wifiType = "6 (802.11ax)"
                case 7: info.wifiType = "7 (802.11be)"
                default: break
                }
            }
            guard card.ssidData() == target else { return MacResult(.failed, "Network changed. Try again.") }
        } else {
            let profiles = savedProfiles(card)[target] ?? []
            func rank(_ item: CWNetwork) -> (Int, Int, Int) {
                (item.supportsSecurity(.none) ? 0 : 1, profiles.contains { matches(item, $0) } ? 1 : 0, item.rssiValue)
            }
            var candidates = card.cachedScanResults()?.filter { $0.ssidData == target } ?? []
            if candidates.isEmpty {
                candidates = try card.scanForNetworks(withName: ssid).filter { $0.ssidData == target }
            }
            guard let item = candidates.max(by: { rank($0) < rank($1) }),
                  !item.supportsSecurity(.none) || !profiles.contains(where: { $0.security != .none })
            else { return MacResult(.failed, "Network not found. Check Location access on Mac.") }
            info.security = security(item)
            info.rssi = item.rssiValue
            channel = item.wlanChannel
        }
        if let channel {
            info.channel = channel.channelNumber
            switch channel.channelBand {
            case .band2GHz: info.band = "2.4 GHz"
            case .band5GHz: info.band = "5 GHz"
            case .band6GHz: info.band = "6 GHz"
            default: break
            }
        }
        var result = MacResult()
        result.networkDetails = info
        return result
    }

    // Never substitute the default route. It may belong to Ethernet or a VPN.
    static func addAddresses(to info: inout NetworkDetails, device: String,
                             state: [String: [String: Any]], extended: Bool = false) {
        guard info.connected else { return }
        func service(_ family: String) -> String? {
            state.first {
                $0.key.hasPrefix("State:/Network/Service/") && $0.key.hasSuffix("/" + family) &&
                $0.value["InterfaceName"] as? String == device
            }.map { String($0.key.dropLast(family.count)) }
        }
        guard let base = service("IPv4") ?? (extended ? service("IPv6") : nil) else { return }
        if let ip = state[base + "IPv4"], ip["InterfaceName"] as? String == device {
            info.address = (ip["Addresses"] as? [String])?.first
            info.subnet = (ip["SubnetMasks"] as? [String])?.first
            info.router = ip["Router"] as? String
        }
        let setup = "Setup:" + base.dropFirst(6)
        let custom = state[setup + "DNS"]?["ServerAddresses"] as? [String]
        let dynamic = state[base + "DNS"]?["ServerAddresses"] as? [String]
        let manual = extended && custom?.isEmpty == false
        info.dns = (manual ? custom : dynamic).map { Array($0.prefix(8)) }
        guard extended else { return }
        if info.dns != nil { info.dnsManual = manual }
        if let ip = state[base + "IPv6"], ip["InterfaceName"] as? String == device {
            info.ipv6 = (ip["Addresses"] as? [String]).map { Array($0.prefix(12)) }
            info.ipv6Router = ip["Router"] as? String
        }
        switch state[setup + "IPv4"]?["ConfigMethod"] as? String {
        case "DHCP": info.ipv4Mode = "Automatic"
        case "Manual": info.ipv4Mode = "Manual"
        case "INFORM": info.ipv4Mode = "DHCP with manual address"
        default: break
        }
        if let proxies = state[setup + "Proxies"] ?? state[base + "Proxies"] {
            func enabled(_ key: String) -> Bool { (proxies[key] as? NSNumber)?.boolValue == true }
            if enabled("ProxyAutoConfigEnable") || enabled("ProxyAutoDiscoveryEnable") {
                info.proxyMode = "Automatic"
            } else {
                info.proxyMode = enabled("HTTPEnable") || enabled("HTTPSEnable") ? "Manual" : "Off"
            }
        }
    }

    // Use the address currently in use on this network, never the permanent
    // hardware identifier when the Mac is using a private Wi-Fi address.
    static func linkAddress(_ device: String) -> String? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return nil }
        defer { freeifaddrs(first) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == AF_LINK,
                  String(cString: entry.pointee.ifa_name) == device else { continue }
            return address.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { link in
                guard let offset = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_data) else { return nil }
                let start = offset + Int(link.pointee.sdl_nlen)
                guard link.pointee.sdl_alen == 6, start + 6 <= Int(link.pointee.sdl_len) else { return nil }
                let bytes = UnsafeRawBufferPointer(start: link, count: Int(link.pointee.sdl_len))
                return bytes[start..<(start + 6)].map { String(format: "%02X", $0) }.joined(separator: ":")
            }
        }
        return nil
    }

    private static func constrainedWiFi(_ device: String) -> Bool? {
        let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
        let ready = DispatchSemaphore(value: 0)
        monitor.pathUpdateHandler = { _ in ready.signal() }
        monitor.start(queue: .global(qos: .utility))
        defer { monitor.cancel() }
        guard ready.wait(timeout: .now() + .milliseconds(350)) == .success else { return nil }
        let path = monitor.currentPath
        guard path.status == .satisfied, path.availableInterfaces.contains(where: { $0.name == device }) else { return nil }
        return path.isConstrained
    }

    enum JoinMode: Equatable {
        case automatic, known, protected, open, password(String)
    }

    enum JoinPlan: Equatable {
        case system, ask, open, password(String), mismatch, unavailable

        static func select(_ mode: JoinMode, secured: Bool, known: Bool, savedProtected: Bool,
                           mixed: Bool) -> Self {
            if mode == .known && !known { return .unavailable }
            if !secured {
                guard !savedProtected, !mixed, mode == .automatic || mode == .known || mode == .open
                else { return .mismatch }
                return .open
            }
            if mode == .open { return .mismatch }
            if case .password(let value) = mode { return .password(value) }
            // networksetup selects by SSID alone. Never use it for a mixed-security name.
            if mixed { return .mismatch }
            return known ? .system : .ask
        }
    }

    private static func useSavedNetwork(interface: String, ssid: String) throws -> Process {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
        task.arguments = ["-setairportnetwork", interface, ssid]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        WiFiJoinGate.shared.track(task)
        return task
    }

    static func join(_ ssid: String, mode: JoinMode, useMenu: Bool,
                     allowed: () -> Bool) throws -> MacResult {
        guard let card = CWWiFiClient.shared().interface(), card.powerOn() else { return unavailable }
        let target = Data(ssid.utf8)
        let candidates = try card.scanForNetworks(withName: ssid).filter { $0.ssidData == target }
        let profiles = savedProfiles(card)[target] ?? []
        let secured = candidates.filter { !$0.supportsSecurity(.none) }
        let pool = secured.isEmpty ? candidates : secured
        let saved = pool.filter { network in profiles.contains { matches(network, $0) } }
        guard let network = (saved.isEmpty ? pool : saved).max(by: { $0.rssiValue < $1.rssiValue }) else {
            return MacResult(.failed, "Network not found. Check Location access on Mac.")
        }
        let plan = JoinPlan.select(mode, secured: !secured.isEmpty, known: !saved.isEmpty,
                                   savedProtected: profiles.contains { $0.security != .none },
                                   mixed: !secured.isEmpty && secured.count != candidates.count)
        let enterprise = security(network) == "Enterprise"
        let manual = MacResult(.failed, "Complete Wi-Fi sign-in on your Mac.")
        let mismatch = MacResult(.failed, "Network security does not match the supplied credentials.")
        if plan == .mismatch { return mismatch }
        if plan == .unavailable { return MacResult(.failed, "This network is no longer known to your Mac.") }
        let oweTransition = secured.isEmpty && network.supportsSecurity(.oweTransition)
        func connected() -> Bool {
            associated(card, target: target, secured: !secured.isEmpty, oweTransition: oweTransition)
        }
        guard allowed() else { return .unauthorized }
        if connected() {
            return confirmJoin(target: target, allowed: allowed, associated: connected, snapshot: read)
        }
        guard allowed() else { return .unauthorized }
        var helper: Process?
        switch plan {
        case .system:
            guard let interface = card.interfaceName else { return noInterface }
            if useMenu, let result = WiFiMenu.submitKnown(ssid, allowed: allowed) {
                guard result.status == .sent || result.status == .completed else { return result }
            } else {
                guard allowed() else { return .unauthorized }
                helper = try useSavedNetwork(interface: interface, ssid: ssid)
            }
        case .ask: return enterprise ? manual : .passwordRequired
        case .password(let password):
            guard !enterprise else { return manual }
            try card.associate(to: network, password: password)
        case .open: try card.associate(to: network, password: nil)
        case .mismatch, .unavailable: return mismatch
        }
        return confirmJoin(target: target, allowed: allowed, associated: connected, snapshot: read,
                           helper: helper)
    }

    static func associated(_ card: CWInterface, target: Data, secured: Bool, oweTransition: Bool = false) -> Bool {
        let current = card.security()
        return card.ssidData() == target && matchesAssociation(current, secured: secured, oweTransition: oweTransition)
    }

    // A transition AP can advertise both .none and .oweTransition. Its encrypted
    // open link is never proof of a password-protected association.
    static func matchesAssociation(_ current: CWSecurity, secured: Bool, oweTransition: Bool) -> Bool {
        switch current {
        case .unknown: false
        case .none: !secured
        case .OWE, .oweTransition: !secured && oweTransition
        default: secured
        }
    }

    // A successful process exit alone is not a Wi-Fi receipt. Require two
    // seconds of matching samples and a fresh snapshot, without resubmission.
    static func confirmJoin(target: Data, allowed: () -> Bool, associated: () -> Bool,
                            snapshot: () -> MacSnapshot, helper: Process? = nil,
                            wait: () -> Void = { Thread.sleep(forTimeInterval: 0.2) }) -> MacResult {
        let log = RemoteLog(category: "wifi")
        var matches = 0
        let deadline = ContinuousClock.now + .seconds(6)
        for attempt in 0...30 {
            guard allowed(), ContinuousClock.now < deadline else { break }
            let running = helper?.isRunning == true
            if let helper, !running, helper.terminationReason != .exit || helper.terminationStatus != 0 {
                log.error("Saved network helper failed, status=\(helper.terminationStatus)")
                return MacResult(.failed, "Could not join the saved network. Check Wi-Fi on your Mac.")
            }
            matches = associated() ? matches + 1 : 0
            if matches >= 11 && !running {
                let state = snapshot()
                guard allowed(), ContinuousClock.now < deadline else { break }
                if state.wifi == true, state.ssid.map({ Data($0.utf8) }) == target, associated() {
                    log.info("Wi-Fi association confirmed")
                    return MacResult(snapshot: state)
                }
                matches = 0
            }
            guard attempt < 30, ContinuousClock.now < deadline else { break }
            wait()
        }
        if let helper, helper.isRunning {
            helper.terminate()
            log.error("Requested saved network helper termination")
        }
        log.error("Wi-Fi association unconfirmed")
        return MacResult(.unknown, "Could not confirm the Wi-Fi connection on your Mac.")
    }
}
