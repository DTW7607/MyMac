/// Keep one in-flight write and one replaceable target. Do not replay a
/// stale position after an error, a disconnect or a rapid change of direction.
public struct VolumeUpdates: Sendable {
    private var inFlight: Int?
    public private(set) var dragging = false
    public private(set) var released = false

    public mutating func editing(_ active: Bool) {
        dragging = active
        released = !active && target != nil
    }
    public private(set) var target: Int?
    public private(set) var position: Double?

    public init() {}

    /// Returns a level only when the sender needs to start a new write.
    public mutating func change(to level: Int) -> Int? {
        guard (0...100).contains(level) else { return nil }
        position = Double(level)
        target = level
        guard inFlight == nil else { return nil }
        inFlight = level
        return level
    }

    /// Keep the continuous local position even between integer wire values.
    public mutating func move(to position: Double) -> Bool {
        guard (0...100).contains(position) else { return false }
        let start = change(to: Int(position.rounded())) != nil
        self.position = position
        return start
    }

    /// Capture the latest sample when the gesture settles, not the first
    /// sample which started the sender task.
    public mutating func commit() -> Int? {
        inFlight = target
        return inFlight
    }

    /// Called once per receipt. A device may round a level, so the same
    /// request must never be retried just because its readback differs.
    public mutating func finish(actual: Int?) -> Int? {
        // A late reply to an earlier release cannot end a new gesture.
        if dragging, let target { return target }
        guard let actual, let target, target != inFlight, target != actual else {
            self = Self()
            return nil
        }
        inFlight = target
        return target
    }
}
