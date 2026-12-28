import Foundation

public enum SensorKind: String, Sendable {
    case accel, gyro
}

/// One reading of the accelerometer or the gyroscope.
public struct SensorReading: Sendable {
    public var kind: SensorKind
    public var value: Vec3
    /// When the sensor took it, in the system's clock ticks.
    public var tick: UInt64
    /// The same moment in Unix time, in seconds.
    public var time: Double

    public init(kind: SensorKind, value: Vec3, tick: UInt64, time: Double) {
        self.kind = kind
        self.value = value
        self.tick = tick
        self.time = time
    }
}

extension [SensorReading] {
    /// The two sensors queue their readings apart, so fetching a few at once gets
    /// all of one and then all of the other. This puts them back in the order they
    /// were taken. The sensors read at the same instants, and there rotation goes
    /// first, which is how the pairs nearly always arrive one by one.
    public mutating func sortAsTaken() {
        sort { ($0.tick, $0.kind == .gyro ? 0 : 1) < ($1.tick, $1.kind == .gyro ? 0 : 1) }
    }
}
