import Foundation

/// Left/right classifier trained from calibration knocks, on `Tap.sideFeatures`.
///
/// Diagonal linear discriminant: each feature is modelled as a Gaussian with a
/// per-side mean and a shared variance, so `score` is the log-likelihood ratio
/// of left over right. Scores from several knocks in one pattern simply add up.
public struct SideModel: Codable, Equatable, Sendable {
    public var meanLeft: [Double]
    public var meanRight: [Double]
    public var variance: [Double]
    /// Leave-one-out accuracy on the calibration knocks, 0...1.
    public var accuracy: Double
    public var samples: Int

    static let regularization = 0.02

    public var isValid: Bool {
        !meanLeft.isEmpty && meanLeft.count == meanRight.count && meanLeft.count == variance.count
            && meanLeft.allSatisfy(\.isFinite) && meanRight.allSatisfy(\.isFinite)
            && variance.allSatisfy { $0.isFinite && $0 > 0 }
            && accuracy.isFinite && (0...1).contains(accuracy) && samples > 2
    }

    /// Positive means left, negative means right.
    public func score(_ f: [Double]) -> Double {
        guard isValid, f.allSatisfy(\.isFinite) else { return 0 }
        var s = 0.0
        for i in 0..<min(f.count, meanLeft.count) {
            let d = meanLeft[i] - meanRight[i]
            let mid = (meanLeft[i] + meanRight[i]) / 2
            s += d / variance[i] * (f[i] - mid)
        }
        return s
    }

    public func score(_ tap: Tap) -> Double { score(tap.sideFeatures) }

    public func classify(_ taps: [Tap]) -> (side: Side, confidence: Double) {
        guard isValid, !taps.isEmpty else { return (.unknown, 0) }
        let s = taps.reduce(0.0) { $0 + score($1) }
        let p = 1 / (1 + exp(-s))
        return (s >= 0 ? .left : .right, max(p, 1 - p))
    }

    /// How much `taps` are like the knocks taught on the side they read as, on
    /// average: 1 for a typical taught knock, 0 for one halfway between the sides.
    ///
    /// `classify` only says which side is nearer. A bump that tips the Mac
    /// neither way is nearer to one of them too, while looking like neither.
    public func likeness(_ taps: [Tap]) -> Double { likeness(taps.map(\.sideFeatures)) }

    func likeness(_ knocks: [[Double]]) -> Double {
        let typical = score(meanLeft)  // and the same below zero for the right
        guard !knocks.isEmpty, typical > 0 else { return 0 }
        return abs(knocks.reduce(0.0) { $0 + score($1) }) / Double(knocks.count) / typical
    }

    public static func train(left: [Tap], right: [Tap]) -> SideModel? {
        train(savedLeft: left.map(\.saved), savedRight: right.map(\.saved))
    }

    /// Learns from taught knocks as `Tap.saved` keeps them. Knocks taught before
    /// the trace existed have fewer values, so the model reads what all of them have.
    public static func train(savedLeft: [[Double]], savedRight: [[Double]]) -> SideModel? {
        let left = savedLeft.map(Tap.sideFeatures(of:)), right = savedRight.map(Tap.sideFeatures(of:))
        let shared = (left + right).map(\.count).min() ?? 0
        return train(left: left.map { Array($0.prefix(shared)) }, right: right.map { Array($0.prefix(shared)) })
    }

    static func train(left: [[Double]], right: [[Double]]) -> SideModel? {
        guard var model = fit(left: left, right: right) else { return nil }
        var correct = 0
        for i in left.indices {
            var rest = left
            let x = rest.remove(at: i)
            if let m = fit(left: rest, right: right), m.score(x) > 0 { correct += 1 }
        }
        for i in right.indices {
            var rest = right
            let x = rest.remove(at: i)
            if let m = fit(left: left, right: rest), m.score(x) < 0 { correct += 1 }
        }
        model.accuracy = Double(correct) / Double(left.count + right.count)
        return model
    }

    static func fit(left: [[Double]], right: [[Double]]) -> SideModel? {
        guard !left.isEmpty, !right.isEmpty, left.count + right.count > 2 else { return nil }
        let dims = left[0].count
        guard dims > 0, (left + right).allSatisfy({ $0.count == dims && $0.allSatisfy(\.isFinite) }) else { return nil }

        func mean(_ rows: [[Double]]) -> [Double] {
            (0..<dims).map { d in rows.reduce(0.0) { $0 + $1[d] } / Double(rows.count) }
        }
        var ml = mean(left)
        var mr = mean(right)
        let dof = Double(left.count + right.count - 2)
        let variance = (0..<dims).map { d -> Double in
            let ss = left.reduce(0.0) { $0 + pow($1[d] - ml[d], 2) }
                + right.reduce(0.0) { $0 + pow($1[d] - mr[d], 2) }
            return ss / dof + regularization
        }

        // With a dozen knocks, weakly separating features add more noise than
        // signal. Keep only the strongest few; a feature whose two means are
        // equal contributes nothing to the score.
        let separation = (0..<dims).map { pow(ml[$0] - mr[$0], 2) / variance[$0] }
        let ranked = separation.indices.sorted { separation[$0] > separation[$1] }
        let best = separation[ranked[0]]
        let keep = Set(ranked.prefix(maxFeatures).filter { separation[$0] >= best * keepFraction })
        for d in 0..<dims where !keep.contains(d) {
            let mid = (ml[d] + mr[d]) / 2
            ml[d] = mid
            mr[d] = mid
        }
        return SideModel(meanLeft: ml, meanRight: mr, variance: variance, accuracy: 0,
                         samples: left.count + right.count)
    }

    static let maxFeatures = 3
    static let keepFraction = 0.3

    /// Indices of the features the model uses.
    public var activeFeatures: [Int] {
        guard isValid else { return [] }
        return meanLeft.indices.filter { meanLeft[$0] != meanRight[$0] }
    }
}
