import Foundation
import Testing
@testable import KnockCore

/// A Mac on its feet. A knock beside the trackpad pitches it and rolls it, and
/// each settles like its own spring, at a speed set by what it's standing on.
/// On something hard the two swing nearly in step: over 40 real knocks, the axis
/// at the peak was within 20° of the axis over the whole knock for 32, though 9
/// peaked while swinging back.
struct RockingMac: Sendable, CustomTestStringConvertible {
    var testDescription: String
    /// Swings a second, and how quickly they die out.
    var pitch: (hz: Double, damping: Double)
    var roll: (hz: Double, damping: Double)

    static let desk = RockingMac(testDescription: "desk", pitch: (34, 0.08), roll: (41, 0.08))
    static let otherDesk = RockingMac(testDescription: "another desk", pitch: (24, 0.05), roll: (27, 0.06))
    static let bed = RockingMac(testDescription: "bed", pitch: (13, 0.3), roll: (9, 0.25))
    static let lap = RockingMac(testDescription: "lap", pitch: (7, 0.4), roll: (11, 0.3))

    /// `count` knocks on one side, as the detector reports them. No two land in
    /// quite the same spot, or equally hard.
    func knocks(_ side: Side, _ count: Int, seed: UInt64) -> [Tap] {
        var state = seed
        func random(_ range: ClosedRange<Double>) -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return range.lowerBound + Double(state >> 33) / Double(1 << 31) * (range.upperBound - range.lowerBound)
        }
        let rate = 800.0
        return (0..<count).compactMap { _ in
            let detector = TapDetector()
            let strength = random(0.7...1.4)
            let toward = 25 * strength * random(0.8...1.2)                                   // pitch, deg/s
            let sideways = 18 * strength * random(0.7...1.3) * (side == .left ? -1 : 1)      // roll, deg/s
            let start = 0.5 + random(0...(1 / rate))
            func swing(_ mode: (hz: Double, damping: Double), _ t: Double) -> Double {
                t < 0 ? 0 : (1 - exp(-t / 0.002)) * exp(-mode.damping * 2 * .pi * mode.hz * t) * cos(2 * .pi * mode.hz * t)
            }
            for i in 0..<Int(0.7 * rate) {
                let t = Double(i) / rate, since = t - start
                let hit = since >= 0 ? 0.25 * strength * exp(-since / 0.004) * cos(2 * .pi * 120 * since) : 0
                detector.addGyro(Vec3(toward * swing(pitch, since) + random(-0.3...0.3),
                                      sideways * swing(roll, since) + random(-0.3...0.3),
                                      random(-0.3...0.3)), at: t)
                if let tap = detector.addAccel(Vec3(random(-0.002...0.002), random(-0.002...0.002), -1 + hit), at: t) {
                    return tap
                }
            }
            return nil
        }
    }
}

struct SideReadingTests {
    private func turned(_ sum: Vec3, _ peak: Vec3) -> Tap {
        Tap(time: 0, magnitude: 0.2, accelFirst: Vec3(0, 0, 1), accelPeak: Vec3(0, 0, 1), gyroSum: sum, gyroPeak: peak)
    }

    @Test func swingingBackHarderThanItWentIsStillTheSameSide() {
        // From the log: three right doubles in a row were refused, each because
        // one of its knocks peaked while the Mac was swinging back.
        let went = turned(Vec3(10, 7, 0.5), Vec3(12, 8, 1))
        let swungBack = turned(Vec3(10, 7, 0.5), Vec3(-15, -10, -1.25))
        for (a, b) in zip(went.sideFeatures, swungBack.sideFeatures) { #expect(abs(a - b) < 0.001) }

        let left = RockingMac.desk.knocks(.left, 10, seed: 1), right = RockingMac.desk.knocks(.right, 10, seed: 2)
        let model = SideModel.train(savedLeft: left.map(\.features), savedRight: right.map(\.features))
        #expect(model?.classify([went]).side == .right)
        #expect(model?.classify([swungBack]).side == .right)
        #expect((model?.classify([swungBack]).confidence ?? 0) > 0.95)
    }

    /// Taught on a desk, then used wherever the Mac ends up.
    @Test(arguments: [RockingMac.desk, .otherDesk, .bed, .lap])
    func readsTheSideWhereverTheMacIs(_ place: RockingMac) throws {
        let model = try #require(SideModel.train(left: RockingMac.desk.knocks(.left, 10, seed: 3),
                                                 right: RockingMac.desk.knocks(.right, 10, seed: 4)))
        #expect(model.accuracy == 1)
        let left = place.knocks(.left, 40, seed: 5), right = place.knocks(.right, 40, seed: 6)
        #expect(left.count == 40 && right.count == 40)
        #expect(left.filter { model.classify([$0]).side == .left }.count >= 39)
        #expect(right.filter { model.classify([$0]).side == .right }.count >= 39)
    }

    @Test func twistingTheMacFlatIsNotTippingIt() {
        #expect(turned(Vec3(1, 1, 20), Vec3(1.5, 1, 30)).sideFeatures.allSatisfy { abs($0) < 0.05 })
        #expect(turned(.zero, .zero).sideFeatures == [0, 0])
    }

    @Test func knocksTaughtBeforeTheTraceStillTeach() throws {
        let left = RockingMac.desk.knocks(.left, 10, seed: 9), right = RockingMac.desk.knocks(.right, 10, seed: 10)
        #expect(left[0].saved.count == Tap.featureCount + Tap.traceCount)
        #expect(left[0].sideFeatures.count == Tap.sideFeatureCount)

        let older = try #require(SideModel.train(savedLeft: left.map(\.features), savedRight: right.map(\.features)))
        #expect(older.meanLeft.count == Tap.sideFeatureCount - 1)
        #expect(older.classify(RockingMac.desk.knocks(.left, 2, seed: 11)).side == .left)
        #expect(older.classify(RockingMac.desk.knocks(.right, 2, seed: 12)).side == .right)

        // One knock without a trace among others that have one.
        let mixed = try #require(SideModel.train(savedLeft: [left[0].features] + left.dropFirst().map(\.saved),
                                                 savedRight: right.map(\.saved)))
        #expect(mixed == older)
        #expect(SideModel.train(savedLeft: [[1, 2]], savedRight: right.map(\.saved)) == nil)
    }
}
