import Foundation

/// Groups knocks into patterns. A pattern ends after `maxGap` seconds of quiet,
/// and only patterns with `minCount...maxCount` knocks are reported.
public struct PatternGrouper: Sendable {
    public var maxGap: Double
    public var minCount: Int
    public var maxCount: Int
    private var taps: [Tap] = []

    public init(maxGap: Double = 0.6, minCount: Int = 2, maxCount: Int = 3) {
        self.maxGap = maxGap
        self.minCount = minCount
        self.maxCount = maxCount
    }

    public var pendingCount: Int { taps.count }
    /// Size of the last group that was dropped for having too few or too many knocks.
    public private(set) var lastRejectedCount: Int?

    /// Add a knock. Returns a finished pattern if this knock came after a gap
    /// that closed the previous one.
    public mutating func add(_ tap: Tap) -> KnockPattern? {
        var finished: KnockPattern?
        if let last = taps.last, tap.time - last.time > maxGap {
            finished = finish()
        }
        taps.append(tap)
        return finished
    }

    /// Call regularly. Returns a pattern once it has been quiet for `maxGap`.
    public mutating func poll(now: Double) -> KnockPattern? {
        guard let last = taps.last, now - last.time > maxGap else { return nil }
        return finish()
    }

    public mutating func reset() {
        taps.removeAll()
        lastRejectedCount = nil
    }

    public mutating func clearRejected() {
        lastRejectedCount = nil
    }

    /// Turns a burst of hits into deliberate knocks; teaching learns it per person.
    public var rule = CountRule.standard

    /// Knocks dropped as noise or echo from the last finished group.
    public private(set) var lastDroppedCount = 0

    private mutating func finish() -> KnockPattern? {
        defer { taps.removeAll() }
        let kept = rule.knocks(taps)
        lastDroppedCount = taps.count - kept.count
        guard (minCount...maxCount).contains(kept.count) else {
            lastRejectedCount = kept.count
            return nil
        }
        lastRejectedCount = nil
        return KnockPattern(taps: kept)
    }
}
