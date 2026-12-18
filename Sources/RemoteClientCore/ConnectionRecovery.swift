import Foundation

/// Presentation hints only. Never use a previous reading to enable controls.
public struct ConnectionRecovery: Sendable {
    public private(set) var mac: UUID?
    public private(set) var brightness: Int?

    public init() {}

    public mutating func update(status: RemoteClient.Status, previousMac: UUID?, brightness: Int?) {
        switch status {
        case .connecting, .securing, .scanning:
            if let previousMac, previousMac != mac {
                mac = previousMac
                self.brightness = brightness
            }
        case .connected:
            // Keep the disabled placeholder until the first display readback.
            break
        default:
            self = Self()
        }
    }
}
