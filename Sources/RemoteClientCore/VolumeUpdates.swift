/// Keep one in-flight write and one replaceable target. Do not replay a
/// stale position after an error, a disconnect or a rapid change of direction.
public struct VolumeUpdates: Sendable {
    private var inFlight: Int?
    public private(set) var target: Int?

    public init() {}

    /// Returns a level only when the sender needs to start a new write.
    public mutating func change(to level: Int) -> Int? {
        guard (0...100).contains(level) else { return nil }
        target = level
        guard inFlight == nil else { return nil }
        inFlight = level
        return level
    }

    /// Called once per receipt. A device may round a level, so the same
    /// request must never be retried just because its readback differs.
    public mutating func finish(actual: Int?) -> Int? {
        guard let actual, let target, target != inFlight, target != actual else {
            self = Self()
            return nil
        }
        inFlight = target
        return target
    }
}
