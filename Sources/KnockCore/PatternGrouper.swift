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

    /// A knock under this fraction of the strongest knock in its group is
    /// noise (a bump, a speaker click, chassis rattle), not a deliberate knock.
    public static let weakRatio = 0.3
    /// A knock this soon after the previous one and under `echoRatio` of its
    /// strength is that knock's echo. Real repeated knocks are evenly strong.
    public static let echoWindow = 0.16
    public static let echoRatio = 0.5

    /// Drops weak noise and echoes so they can't turn a ×2 into a ×3.
    public static func deliberateKnocks(_ taps: [Tap]) -> [Tap] {
        guard let strongest = taps.map(\.magnitude).max() else { return [] }
        var kept: [Tap] = []
        for tap in taps where tap.magnitude >= strongest * weakRatio {
            if let previous = kept.last, tap.time - previous.time < echoWindow,
               tap.magnitude < previous.magnitude * echoRatio {
                continue
            }
            kept.append(tap)
        }
        return kept
    }

    /// Knocks dropped as noise or echo from the last finished group.
    public private(set) var lastDroppedCount = 0

    private mutating func finish() -> KnockPattern? {
        defer { taps.removeAll() }
        let kept = Self.deliberateKnocks(taps)
        lastDroppedCount = taps.count - kept.count
        guard (minCount...maxCount).contains(kept.count) else {
            lastRejectedCount = kept.count
            return nil
        }
        lastRejectedCount = nil
        return KnockPattern(taps: kept)
    }
}
