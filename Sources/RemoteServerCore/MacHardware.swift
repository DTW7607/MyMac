import AudioToolbox
import CoreAudio
import CoreGraphics
import CoreWLAN
import Foundation
import IOKit.ps
import RemoteProtocol
import SystemConfiguration

/// One real volume-key event requests the macOS HUD. Stage at the adjacent
/// system notch, then restore the exact target after the key has settled.
struct VolumeStep: Equatable {
    let anchor: Float32
    let command: Command

    init?(current: Float32, target: Int) {
        guard (0...1).contains(current), (0...100).contains(target),
              Int((current * 100).rounded()) != target else { return nil }
        let notch = target == 0 ? 0 : max(1, (target * 16 + 50) / 100)
        // Even a tiny downward move must not stage a louder notch first.
        let up = notch > 0 && Float32(notch + 1) / 16 > current
        command = up ? .volumeUp : .volumeDown
        anchor = Float32(notch + (up ? -1 : 1)) / 16
    }
}

enum MacHardware {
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

    static func audio(_ percent: Int?) -> Int? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID()
        var size = UInt32(MemoryLayout.size(ofValue: device))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                         &size, &device) == noErr, device != kAudioObjectUnknown else { return nil }
        address.mScope = kAudioDevicePropertyScopeOutput
        for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyVolumeScalar] {
            address.mSelector = selector
            guard AudioObjectHasProperty(device, &address) else { continue }
            var level: Float32 = 0
            size = UInt32(MemoryLayout.size(ofValue: level))
            if let percent {
                var writable: DarwinBoolean = false
                guard AudioObjectIsPropertySettable(device, &address, &writable) == noErr,
                      writable.boolValue else { continue }
                guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &level) == noErr,
                      (0...1).contains(level) else { continue }
                let original = level
                var native = false
                if let step = VolumeStep(current: original, target: percent),
                   KeyInjector.isTrusted, !muted(device) {
                    var anchor = step.anchor
                    if AudioObjectSetPropertyData(device, &address, 0, nil, size, &anchor) == noErr {
                        // The control executor is serial and never runs on the main queue.
                        let output = device
                        native = DispatchQueue.main.sync {
                            guard isDefaultOutput(output) else { return false }
                            KeyInjector().tap(step.command)
                            return true
                        }
                        if native {
                            // Hardware keys are asynchronous. As soon as the device
                            // acknowledges the step, release the next slider update.
                            let expected = anchor + (step.command == .volumeUp ? 1 : -1) / Float32(16)
                            waitForLevel(expected, device: device, address: address, attempts: 18)
                        }
                    }
                }
                guard isDefaultOutput(device) else {
                    var restore = original
                    _ = AudioObjectSetPropertyData(device, &address, 0, nil, size, &restore)
                    return nil
                }
                level = Float32(percent) / 100
                guard AudioObjectSetPropertyData(device, &address, 0, nil, size, &level) == noErr else {
                    var restore = original
                    _ = AudioObjectSetPropertyData(device, &address, 0, nil, size, &restore)
                    return nil
                }
                waitForLevel(level, device: device, address: address, attempts: 8)
                if !native, AudioObjectGetPropertyData(device, &address, 0, nil, &size, &level) == noErr,
                   (0...1).contains(level) {
                    let actual = Int((level * 100).rounded())
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: MacControl.volumeFeedback, object: actual)
                    }
                }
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
            Thread.sleep(forTimeInterval: 0.01)
            if AudioObjectGetPropertyData(device, &property, 0, nil, &size, &actual) == noErr,
               abs(actual - expected) < 0.005 { break }
        }
    }

    private static func isDefaultOutput(_ expected: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var current = AudioDeviceID()
        var size = UInt32(MemoryLayout.size(ofValue: current))
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                          &size, &current) == noErr && current == expected
    }

    private static func muted(_ device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var flag = UInt32()
        var size = UInt32(MemoryLayout.size(ofValue: flag))
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &flag) == noErr && flag != 0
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

    static func wifi(_ enabled: Bool) throws -> MacResult {
        guard let card = CWWiFiClient.shared().interface() else { return noInterface }
        if card.powerOn() != enabled { try card.setPower(enabled) }
        return card.powerOn() == enabled ? MacResult(snapshot: read()) : MacResult(.unknown, "Check Wi-Fi power.")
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

    static func scan(includeKnown: Bool, onlyKnown: Bool = false) throws -> MacResult {
        guard let card = CWWiFiClient.shared().interface(), card.powerOn() else { return unavailable }
        let networks = try card.scanForNetworks(withName: nil)
        let saved = includeKnown ? savedProfiles(card) : [:]
        var strongest: [Data: NearbyNetwork] = [:]
        for network in networks {
            guard let ssid = network.ssid, !ssid.isEmpty, let data = network.ssidData,
                  data == Data(ssid.utf8) else { continue }
            let profiles = saved[data] ?? []
            let known = profiles.contains { matches(network, $0) }
            let kind = security(network)
            // An open namesake must never hide a secured access point or saved profile.
            if kind == "open" && profiles.contains(where: { $0.security != .none }) { continue }
            if onlyKnown && !known { continue }
            let candidate = NearbyNetwork(ssid: ssid, rssi: network.rssiValue, security: kind, known: known ? true : nil)
            if let old = strongest[data] {
                func rank(_ item: NearbyNetwork) -> (Int, Int, Int) {
                    (item.security == "open" ? 0 : 1, item.known == true ? 1 : 0, item.rssi)
                }
                if rank(old) >= rank(candidate) { continue }
            }
            strongest[data] = candidate
        }
        if !networks.isEmpty && networks.allSatisfy({ $0.ssid == nil }) { return unavailable }
        var result = MacResult()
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

    static func details(_ ssid: String) throws -> MacResult {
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
               let store = SCDynamicStoreCreate(nil, "LazyRemote" as CFString, nil, nil),
               let state = SCDynamicStoreCopyMultiple(store, nil,
                    ["State:/Network/Service/[^/]+/IPv4", "State:/Network/Service/[^/]+/DNS"] as CFArray)
                    as? [String: [String: Any]] {
                addAddresses(to: &info, device: device, state: state)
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
    static func addAddresses(to info: inout NetworkDetails, device: String, state: [String: [String: Any]]) {
        guard info.connected, let (key, ip) = state.first(where: {
            $0.key.hasSuffix("/IPv4") && $0.value["InterfaceName"] as? String == device
        }) else { return }
        info.address = (ip["Addresses"] as? [String])?.first
        info.subnet = (ip["SubnetMasks"] as? [String])?.first
        info.router = ip["Router"] as? String
        let servers = state[String(key.dropLast(4)) + "DNS"]?["ServerAddresses"] as? [String]
        info.dns = servers.map { Array($0.prefix(8)) }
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

    private static func useSavedNetwork(interface: String, ssid: String) throws -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
        task.arguments = ["-setairportnetwork", interface, ssid]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in done.signal() }
        try task.run()
        guard done.wait(timeout: .now() + 9) == .success else {
            if task.isRunning { task.terminate() }
            return false
        }
        // Some failures exit with status zero. The caller checks the actual association.
        return true
    }

    static func join(_ ssid: String, mode: JoinMode, allowed: () -> Bool) throws -> MacResult {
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
        func connected() -> Bool {
            let current = card.security()
            return card.ssidData() == target && current != .unknown && (current == .none) == secured.isEmpty
        }
        if connected() { return MacResult(snapshot: read()) }
        guard allowed() else { return .unauthorized }
        switch plan {
        case .system:
            guard let interface = card.interfaceName else { return noInterface }
            guard try useSavedNetwork(interface: interface, ssid: ssid) else {
                return MacResult(.unknown, "Could not confirm the connected network.", snapshot: read())
            }
        case .ask: return enterprise ? manual : .passwordRequired
        case .password(let password):
            guard !enterprise else { return manual }
            do { try card.associate(to: network, password: password) }
            catch { return MacResult(.failed, "Could not join. Check the password and try again.") }
        case .open: try card.associate(to: network, password: nil)
        case .mismatch, .unavailable: return mismatch
        }
        for _ in 0..<12 {
            if connected() { return MacResult(snapshot: read()) }
            Thread.sleep(forTimeInterval: 0.2)
        }
        if plan == .system && enterprise { return manual }
        return MacResult(.unknown, "Could not confirm the connected network.", snapshot: read())
    }
}
