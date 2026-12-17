import CoreGraphics
import Foundation

/// A key is tentative until a finger lifts or the hold timer fires. Cancellation
/// is final for the current touch, even when the finger slides back to its origin.
public struct RemoteKeyPress {
    public enum Action: Equatable { case tap, beginHold, endHold }
    public static let holdDuration: Duration = .milliseconds(350)
    private enum State { case idle, waiting, holding }
    private var state: State = .idle
    private var origin: CGPoint = .zero
    public var isActive: Bool { state != .idle }

    public init() {}

    public mutating func begin(at point: CGPoint) {
        guard !isActive else { return }
        origin = point
        state = .waiting
    }

    public mutating func move(to point: CGPoint, inside: Bool) -> Action? {
        guard inside, hypot(point.x - origin.x, point.y - origin.y) <= 10 else {
            return cancel()
        }
        return nil
    }

    public mutating func hold() -> Action? {
        guard state == .waiting else { return nil }
        state = .holding
        return .beginHold
    }

    public mutating func lift(at point: CGPoint, inside: Bool) -> Action? {
        if let release = move(to: point, inside: inside) { return release }
        guard state == .waiting else { return cancel() }
        state = .idle
        return .tap
    }

    public mutating func cancel() -> Action? {
        defer { state = .idle }
        return state == .holding ? .endHold : nil
    }
}
