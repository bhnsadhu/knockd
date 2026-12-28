import Foundation

/// How a burst of detected hits becomes a count of deliberate knocks.
///
/// A firm knock is often followed by chassis rattle within about 0.2 s and by
/// a softer thud as the hand comes to rest. Both look like knocks to the
/// sensor. Rattle and the hand are dropped before the side is read, so they
/// can't sway it.
public struct CountRule: Equatable, Sendable {
    /// A hit this soon after a counted knock, and weaker than it, is rattle.
    public var refractory: Double
    /// A hit under this fraction of the burst's strongest is noise.
    public var weakRatio: Double
    /// A last hit under this fraction of the knock before it is the hand
    /// coming to rest. Zero turns this off.
    public var trailingRatio: Double
    /// A harder hit this soon after another is the same knock arriving.
    public var fastestPair: Double

    public init(refractory: Double, weakRatio: Double, trailingRatio: Double, fastestPair: Double = 0) {
        self.refractory = refractory
        self.weakRatio = weakRatio
        self.trailingRatio = trailingRatio
        self.fastestPair = fastestPair
    }

    /// Knocks in a pattern are about as hard as each other: the least even one
    /// knocked on purpose in the log was 0.43. A light tap and then a hard hit
    /// that ran an action by themselves were 0.21.
    ///
    /// The fastest double knocked on purpose was 0.22 s apart. Three pairs of
    /// bumps that ran an action by themselves were 0.12 to 0.13 s apart.
    public static let standard = CountRule(refractory: 0.2, weakRatio: 0.3, trailingRatio: 0.5, fastestPair: 0.18)

    /// The hits in `taps` that are deliberate knocks.
    public func knocks(_ taps: [Tap]) -> [Tap] {
        guard let strongest = taps.map(\.magnitude).max() else { return [] }
        var kept: [Tap] = []
        for tap in taps where tap.magnitude >= strongest * weakRatio {
            if let previous = kept.last {
                let gap = tap.time - previous.time
                if tap.magnitude < previous.magnitude {
                    if gap < refractory { continue }
                } else if gap < fastestPair {
                    kept.removeLast()  // one knock, and this is the hard part of it
                }
            }
            kept.append(tap)
        }
        if trailingRatio > 0, kept.count > 1,
           kept[kept.count - 1].time - kept[kept.count - 2].time <= Self.restWindow,
           kept[kept.count - 1].magnitude < kept[kept.count - 2].magnitude * trailingRatio {
            kept.removeLast()
        }
        return kept
    }

    /// The hand comes to rest 0.25 to 0.55 s after the last knock in the log.
    /// A softer hit later than this is a slow last knock, not the hand.
    public static let restWindow = 0.7
}
