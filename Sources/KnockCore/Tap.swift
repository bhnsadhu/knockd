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
    /// rotation (deg/s), in each of the `traceBins` time slices. Kept with
    /// what teaching learns, so better side features can be tried later
    /// without teaching again. Nil from an older sensor service.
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
    public static let traceBins: [Double] = [0, 0.002, 0.005, 0.01, 0.02, 0.04, 0.08]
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

    /// Strength-independent direction features (12 values) for the side classifier.
    public var features: [Double] {
        accelFirst.unit.array + gyroSum.unit.array + accelPeak.unit.array + gyroPeak.unit.array
    }
}

/// A burst of knocks close together in time.
public struct KnockPattern: Equatable, Sendable {
    public var taps: [Tap]
    public var count: Int { taps.count }

    public init(taps: [Tap]) {
        self.taps = taps
    }
}
