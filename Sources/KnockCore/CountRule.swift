import Foundation

/// How a burst of detected hits becomes a count of deliberate knocks.
///
/// A firm knock is often followed by chassis rattle within about 0.2 s and by
/// a softer thud as the hand comes to rest. Both look like knocks to the
/// sensor, and a soft real knock looks like them too, so no single rule fits
/// everyone. Teaching picks the candidate that reads the user's own patterns
/// best (see `best(for:)`).
public struct CountRule: Codable, Equatable, Sendable {
    /// A hit this soon after a counted knock, and weaker than it, is rattle.
    public var refractory: Double
    /// A hit under this fraction of the burst's strongest is noise.
    public var weakRatio: Double
    /// A last hit under this fraction of the knock before it is the hand
    /// coming to rest. Zero turns this off.
    public var trailingRatio: Double

    public init(refractory: Double, weakRatio: Double, trailingRatio: Double) {
        self.refractory = refractory
        self.weakRatio = weakRatio
        self.trailingRatio = trailingRatio
    }

    /// Used until teaching has picked one.
    public static let standard = CountRule(refractory: 0.2, weakRatio: 0.2, trailingRatio: 0.5)

    /// What teaching chooses from, `standard` first so it wins ties.
    public static let candidates: [CountRule] = {
        var rules = [standard]
        for refractory in [0.2, 0.12, 0.16, 0.24] {
            for weakRatio in [0.2, 0.3] {
                for trailingRatio in [0.5, 0.75, 0] {
                    let rule = CountRule(refractory: refractory, weakRatio: weakRatio, trailingRatio: trailingRatio)
                    if !rules.contains(rule) { rules.append(rule) }
                }
            }
        }
        return rules
    }()

    public var isValid: Bool {
        refractory.isFinite && (0...0.5).contains(refractory)
            && weakRatio.isFinite && (0...1).contains(weakRatio)
            && trailingRatio.isFinite && (0...1).contains(trailingRatio)
    }

    /// The hits in `taps` that are deliberate knocks.
    public func knocks(_ taps: [Tap]) -> [Tap] {
        guard let strongest = taps.map(\.magnitude).max() else { return [] }
        var kept: [Tap] = []
        for tap in taps where tap.magnitude >= strongest * weakRatio {
            if let previous = kept.last, tap.time - previous.time < refractory,
               tap.magnitude < previous.magnitude {
                continue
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

    /// The candidate that counts the most of these labelled bursts right.
    public static func best(for bursts: [(taps: [Tap], count: Int)]) -> CountRule {
        var best = standard
        var bestScore = -1
        for rule in candidates {
            let score = bursts.filter { rule.knocks($0.taps).count == $0.count }.count
            if score > bestScore {
                best = rule
                bestScore = score
            }
        }
        return best
    }
}
