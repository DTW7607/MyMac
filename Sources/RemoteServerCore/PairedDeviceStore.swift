import RemoteProtocol
import Foundation

/// A pending or approved device. Its granted scope determines permitted actions.
public struct PairedDevice: Identifiable, Sendable, Equatable {
  public let id: UUID
  public var name: String
  public var isApproved: Bool
  public var isConnected: Bool

  public var scope: DeviceScope?
  public var code: String?

  public init(id: UUID, name: String, isApproved: Bool, isConnected: Bool, scope: DeviceScope? = nil, code: String? = nil) {
    self.scope = scope
    self.code = code
    self.id = id
    self.name = name
    self.isApproved = isApproved
    self.isConnected = isConnected
  }

  /// Enough of the identifier to tell two same-named iPhones apart.
  public var shortID: String { String(id.uuidString.prefix(4)) }
}
