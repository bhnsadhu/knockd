import Foundation

public enum Side: String, Codable, Sendable {
    case left, right, unknown
}

/// One detected knock, with the motion signature used to tell left from right.
public struct Tap: Codable, Equatable, Sendable {
    /// Unix time (seconds) when the knock started.
    public var time: Double
    /// Peak high-passed acceleration, in g.
    public var magnitude: Double
    /// High-passed acceleration at the first sample over the threshold.
    public var accelFirst: Vec3
    /// High-passed acceleration at the peak.
    public var accelPeak: Vec3
    /// Sum of high-passed rotation rate over the knock window.
    public var gyroSum: Vec3
    /// High-passed rotation rate at its peak.
    public var gyroPeak: Vec3
    /// The first 80 ms of the knock: mean high-passed acceleration (g), then
    /// rotation (deg/s), in each of the `traceBins` time slices. Nil from an
    /// older sensor service.
    public var trace: [Double]?

    public init(time: Double, magnitude: Double, accelFirst: Vec3, accelPeak: Vec3, gyroSum: Vec3, gyroPeak: Vec3,
                trace: [Double]? = nil) {
        self.time = time
        self.magnitude = magnitude
        self.accelFirst = accelFirst
        self.accelPeak = accelPeak
        self.gyroSum = gyroSum
        self.gyroPeak = gyroPeak
        self.trace = trace
    }

    /// Edges of the trace's time slices, in seconds after the knock starts.
    public static let traceBins: [Double] = [0, 0.002, 0.005, 0.01, 0.015, 0.03, 0.08]
    /// Values in a full trace: 3 axes × 2 sensors per slice.
    public static let traceCount = (traceBins.count - 1) * 6

    /// The trace as directions: each sensor's half scaled to unit length, so
    /// how hard you knocked drops out and the shape over time stays.
    public var traceFeatures: [Double] {
        guard let trace, trace.count == Self.traceCount else { return [] }
        func unit(_ v: ArraySlice<Double>) -> [Double] {
            let n = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
            return n > 0 ? v.map { $0 / n } : Array(v)
        }
        return unit(trace[..<(Self.traceCount / 2)]) + unit(trace[(Self.traceCount / 2)...])
    }

    /// Values in `features`.
    public static let featureCount = 12

    /// The knock's directions (12 values), without how hard it was.
    public var features: [Double] {
        accelFirst.unit.array + gyroSum.unit.array + accelPeak.unit.array + gyroPeak.unit.array
    }

    /// What teaching keeps of a knock: everything `sideFeatures(of:)` reads and
    /// more, so a better side model can learn from knocks already taught.
    public var saved: [Double] { features + traceFeatures }

    /// How the knock tipped the Mac, for telling left from right. See `sideFeatures(of:)`.
    public var sideFeatures: [Double] { Self.sideFeatures(of: saved) }

    /// Values in `sideFeatures` for a knock with a trace; one fewer without.
    public static let sideFeatureCount = 3

    /// How a saved knock tipped the Mac: over the whole knock, at its hardest,
    /// and in its first `earlyTurn` seconds. Each value runs from -1 to 1.
    ///
    /// A knock beside the trackpad pitches the Mac toward you and rolls it
    /// toward that side. A moment later it swings back, sometimes harder than
    /// it went, so the direction it turns flips within one knock and says little
    /// about the side. But pitch and roll swing back nearly in step, so pitch
    /// times roll keeps its sign: one for the left, the other for the right.
    public static func sideFeatures(of saved: [Double]) -> [Double] {
        guard saved.count >= featureCount else { return [] }

        /// Pitch times roll as a share of all turning, over some rotations in `saved`.
        func tip(_ rotations: [(index: Int, weight: Double)]) -> Double {
            var product = 0.0, total = 0.0
            for (i, weight) in rotations {
                product += weight * 2 * saved[i] * saved[i + 1]
                total += weight * (saved[i] * saved[i] + saved[i + 1] * saved[i + 1] + saved[i + 2] * saved[i + 2])
            }
            return total > 1e-12 ? product / total : 0
        }

        let gyroSum = 3, gyroPeak = 9  // where they are in `features`
        var values = [tip([(gyroSum, 1)]), tip([(gyroPeak, 1)])]
        if saved.count >= featureCount + traceCount {
            let gyroTrace = featureCount + traceCount / 2
            values.append(tip(traceBins.indices.dropLast().filter { traceBins[$0 + 1] <= earlyTurn }.map {
                (gyroTrace + $0 * 3, traceBins[$0 + 1] - traceBins[$0])
            }))
        }
        return values
    }

    /// Later than this, pitch and roll have drifted out of step by an amount
    /// that depends on what the Mac is standing on, not on where you knocked.
    static let earlyTurn = 0.015
}

/// A burst of knocks close together in time.
public struct KnockPattern: Equatable, Sendable {
    public var taps: [Tap]
    public var count: Int { taps.count }

    public init(taps: [Tap]) {
        self.taps = taps
    }
}
