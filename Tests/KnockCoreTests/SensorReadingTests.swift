import Foundation
import Testing
@testable import KnockCore

/// The service fetches readings a few at a time, and gets the accelerometer's
/// and the gyroscope's one after the other.
struct SensorReadingTests {
    /// Three seconds of both sensors, with three knocks in them.
    private let taken: [SensorReading] = (0..<2415).flatMap { i -> [SensorReading] in
        let time = Double(i) / 805
        var hit = 0.0, turn = 0.0
        for knock in [1.0, 1.35, 1.7] where time >= knock {
            let since = time - knock
            hit += 0.3 * exp(-since / 0.01) * cos(2 * .pi * 120 * since)
            turn += 20 * exp(-since / 0.05) * sin(2 * .pi * 34 * since)
        }
        return [SensorReading(kind: .gyro, value: Vec3(turn, turn / 2, 0), tick: UInt64(i) * 29_814, time: time),
                SensorReading(kind: .accel, value: Vec3(hit, 0, -1), tick: UInt64(i) * 29_814, time: time)]
    }

    private func knocks(in readings: [SensorReading]) -> [Tap] {
        let detector = TapDetector()
        return readings.compactMap { reading in
            guard reading.kind == .accel else {
                detector.addGyro(reading.value, at: reading.time)
                return nil
            }
            return detector.addAccel(reading.value, at: reading.time)
        }
    }

    /// Fetched every 1.24, 20 and 160 ms.
    @Test(arguments: [1, 16, 129])
    func knocksAreTheSameHoweverManyReadingsComeAtOnce(_ count: Int) {
        let fetched = stride(from: 0, to: taken.count, by: count * 2).flatMap { start -> [SensorReading] in
            let batch = taken[start..<min(start + count * 2, taken.count)]
            var readings = batch.filter { $0.kind == .accel } + batch.filter { $0.kind == .gyro }
            readings.sortAsTaken()
            return readings
        }
        let heard = knocks(in: fetched)
        #expect(heard.count == 3)
        #expect(heard == knocks(in: taken))
    }
}
