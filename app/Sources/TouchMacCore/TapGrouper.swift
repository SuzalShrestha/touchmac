/// Turns matched taps into single / double gestures. Times are tap onsets, not delivery times.
/// A zone without a double-tap action fires at once; otherwise its single tap
/// waits for a second tap on the same zone.
public struct TapGrouper {
    public enum Gesture: Equatable {
        case single(String)
        case double(String)
    }

    /// Longest time between the starts of the two taps.
    public let gap: Double
    /// A tap is known only after its 60 ms window and a batch delay. The single tap must wait this
    /// much longer than `gap`, or a slow double tap arrives after its first half has already fired.
    public let delivery: Double
    private var pending: (zone: String, onset: Double)?

    public init(gap: Double = 0.45, delivery: Double = 0.1) {
        self.gap = gap
        self.delivery = delivery
    }

    /// When to call `flush`; nil while nothing waits.
    public var deadline: Double? { pending.map { $0.onset + gap + delivery } }

    public mutating func tap(zone: String, onset: Double, wantsDouble: Bool) -> [Gesture] {
        var out: [Gesture] = []
        if let p = pending {
            pending = nil
            if p.zone == zone && onset - p.onset <= gap { return [.double(zone)] }
            out.append(.single(p.zone))
        }
        if wantsDouble { pending = (zone, onset) } else { out.append(.single(zone)) }
        return out
    }

    /// Releases the waiting single tap once its deadline has passed.
    public mutating func flush(at now: Double) -> [Gesture] {
        guard let p = pending, let deadline, now >= deadline else { return [] }
        pending = nil
        return [.single(p.zone)]
    }

    /// Forgets a waiting tap: detection was paused or calibration started.
    public mutating func reset() { pending = nil }
}
