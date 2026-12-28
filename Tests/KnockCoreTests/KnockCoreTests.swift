import XCTest
@testable import KnockCore

final class KnockCoreTests: XCTestCase {
    private func tap(at t: Double) -> Tap {
        Tap(time: t, magnitude: 0.2, accelFirst: Vec3(1, 0, 0), accelPeak: Vec3(1, 0, 0),
            gyroSum: Vec3(0, 1, 0), gyroPeak: Vec3(0, 1, 0))
    }

    // MARK: Grouper

    func testGroupsDoubleKnock() {
        var g = PatternGrouper(maxGap: 0.6)
        XCTAssertNil(g.add(tap(at: 0)))
        XCTAssertNil(g.add(tap(at: 0.3)))
        XCTAssertNil(g.poll(now: 0.8))
        XCTAssertEqual(g.poll(now: 1.0)?.count, 2)
        XCTAssertEqual(g.pendingCount, 0)
    }

    func testGroupsTripleKnock() {
        var g = PatternGrouper(maxGap: 0.6)
        _ = g.add(tap(at: 0))
        _ = g.add(tap(at: 0.25))
        _ = g.add(tap(at: 0.5))
        XCTAssertEqual(g.poll(now: 1.2)?.count, 3)
    }

    func testIgnoresSingleAndTooManyKnocks() {
        var g = PatternGrouper(maxGap: 0.6)
        _ = g.add(tap(at: 0))
        XCTAssertNil(g.poll(now: 1))
        for i in 0..<5 { _ = g.add(tap(at: 2 + Double(i) * 0.2)) }
        XCTAssertNil(g.poll(now: 4))
        XCTAssertEqual(g.lastRejectedCount, 5)
    }

    func testNewKnockAfterGapClosesPreviousPattern() {
        var g = PatternGrouper(maxGap: 0.6)
        _ = g.add(tap(at: 0))
        _ = g.add(tap(at: 0.3))
        XCTAssertEqual(g.add(tap(at: 2))?.count, 2)
        XCTAssertEqual(g.pendingCount, 1)
    }

    func testDropsEchoAndFaintNoiseBeforeCounting() {
        func t(_ time: Double, _ m: Double) -> Tap {
            var x = tap(at: time); x.magnitude = m; return x
        }
        var g = PatternGrouper(maxGap: 0.6)
        _ = g.add(t(0, 0.10)); _ = g.add(t(0.14, 0.044)); _ = g.add(t(0.4, 0.09))
        XCTAssertEqual(g.poll(now: 1.1)?.count, 2)
        XCTAssertEqual(g.lastDroppedCount, 1)

        // A soft but even triple stays a triple.
        _ = g.add(t(2, 0.035)); _ = g.add(t(2.33, 0.017)); _ = g.add(t(2.72, 0.033))
        XCTAssertEqual(g.poll(now: 3.5)?.count, 3)

        // A shorter refractory keeps knocks 0.15 s apart.
        g.rule = CountRule(refractory: 0.12, weakRatio: 0.2, trailingRatio: 0.5)
        _ = g.add(t(5, 0.056)); _ = g.add(t(5.15, 0.085)); _ = g.add(t(5.3, 0.071))
        XCTAssertEqual(g.poll(now: 6)?.count, 3)
    }

    // MARK: Counting rule (bursts from a real teaching session)

    private func burst(_ hits: [(Double, Double)]) -> [Tap] {
        hits.map { var x = tap(at: $0.0); x.magnitude = $0.1; return x }
    }

    func testRattleAsStrongAsTheKnockIsNotAKnock() {
        // "Knock twice": a second hit 0.18 s after the first at 90% of its strength.
        XCTAssertEqual(CountRule.standard.knocks(burst([(0, 0.110), (0.18, 0.099), (0.41, 0.113)])).count, 2)
    }

    func testHandComingToRestAfterTheLastKnockIsNotAKnock() {
        XCTAssertEqual(CountRule.standard.knocks(burst([(0, 0.267), (0.31, 0.234), (0.63, 0.205), (0.99, 0.074)])).count, 3)
        XCTAssertEqual(CountRule.standard.knocks(burst([(0, 0.237), (0.41, 0.227), (0.96, 0.111)])).count, 2)
    }

    func testSlowSoftLastKnockStillCounts() {
        // From the log: 0.242, 0.217, then 0.103 g 0.93 s later is a slow knock, not the hand.
        XCTAssertEqual(CountRule.standard.knocks(burst([(0, 0.242), (0.37, 0.217), (1.30, 0.103)])).count, 3)
    }

    func testLightTapThenHardHitIsNotADouble() {
        // From the log: handling the Mac made these three hits, and they ran an action.
        XCTAssertEqual(CountRule.standard.knocks(burst([(0, 0.064), (0.94, 0.301), (1.18, 0.100)])).count, 1)
        // The least even double knocked on purpose.
        XCTAssertEqual(CountRule.standard.knocks(burst([(0, 0.275), (0.44, 0.643)])).count, 2)
    }

    func testTwoHitsFasterThanAHandAreOneKnock() {
        // From the log: these ran an action by themselves.
        for hits in [[(0, 0.085), (0.13, 0.183)], [(0, 0.046), (0.12, 0.085)]] {
            let knocks = CountRule.standard.knocks(burst(hits))
            XCTAssertEqual(knocks.map(\.magnitude), [hits[1].1])  // the hard part of it is what's kept
        }
        // The fastest double knocked on purpose.
        XCTAssertEqual(CountRule.standard.knocks(burst([(0, 0.110), (0.22, 0.126)])).count, 2)
    }

    func testFourEvenKnocksStayFour() {
        XCTAssertEqual(CountRule.standard.knocks(burst([(0, 0.195), (0.40, 0.157), (0.81, 0.235), (1.23, 0.205)])).count, 4)
    }

    // MARK: Detector

    func testDetectsTwoSyntheticKnocks() {
        let d = TapDetector()
        var seed: UInt64 = 42
        func noise() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return (Double(seed >> 33) / Double(1 << 31) - 0.5) * 0.004
        }
        let rate = 1000.0
        let knockTimes = [1.0, 1.3]
        var taps: [Tap] = []
        for i in 0..<Int(2 * rate) {
            let t = Double(i) / rate
            var a = Vec3(noise(), noise(), -1 + noise())
            var g = Vec3(noise(), noise(), noise())
            for k in knockTimes where t >= k && t < k + 0.005 {
                let decay = exp(-(t - k) / 0.002)
                a += Vec3(0.4, 0, 0.2) * decay
                g += Vec3(0, 30, 0) * decay
            }
            d.addGyro(g, at: t)
            if let tap = d.addAccel(a, at: t) { taps.append(tap) }
        }
        XCTAssertEqual(taps.count, 2)
        XCTAssertEqual(taps.first?.time ?? 0, 1.0, accuracy: 0.002)
        XCTAssertGreaterThan(taps.first?.magnitude ?? 0, 0.2)
        XCTAssertGreaterThan(taps.first?.gyroSum.y ?? 0, 0)
        XCTAssertFalse(d.isMoving)
    }

    /// Runs 2.5 s of quiet sensor data with knocks of the given (time, strength).
    private func detect(_ knocks: [(time: Double, strength: Double)]) -> [Tap] {
        let d = TapDetector()
        var seed: UInt64 = 7
        func noise() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return (Double(seed >> 33) / Double(1 << 31) - 0.5) * 0.004
        }
        var taps: [Tap] = []
        for i in 0..<2500 {
            let t = Double(i) / 1000
            var a = Vec3(noise(), noise(), -1 + noise())
            for k in knocks where t >= k.time && t < k.time + 0.005 {
                a += Vec3(k.strength, 0, 0) * exp(-(t - k.time) / 0.002)
            }
            d.addGyro(Vec3(noise(), noise(), noise()), at: t)
            if let tap = d.addAccel(a, at: t) { taps.append(tap) }
        }
        return taps
    }

    func testSoftFollowUpKnockStillCounts() {
        // 0.03 g is under the 0.05 g bar, but follows a similar knock by 0.3 s.
        XCTAssertEqual(detect([(1.0, 0.06), (1.3, 0.03)]).count, 2)
    }

    func testSoftRingingRightAfterKnockIsNotAKnock() {
        // Chassis ringing 0.13 s after a knock must not count as another knock.
        XCTAssertEqual(detect([(1.0, 0.4), (1.13, 0.03)]).count, 1)
    }

    func testRingingAfterHardKnockIsDroppedAtAnyDelay() {
        for delay in [0.13, 0.2, 0.3, 0.45] {
            XCTAssertEqual(detect([(1.0, 0.4), (1.0 + delay, 0.03)]).count, 1, "delay \(delay)")
        }
    }

    func testEvenDoubleKnockIsKept() {
        XCTAssertEqual(detect([(1.0, 0.2), (1.25, 0.15)]).count, 2)
    }

    func testLoneSoftKnockIsIgnored() {
        XCTAssertEqual(detect([(1.0, 0.03)]).count, 0)
    }

    func testSoftKnockLongAfterFirstIsIgnored() {
        XCTAssertEqual(detect([(0.5, 0.4), (1.8, 0.03)]).count, 1)
    }

    /// A firm knock at 1.0 s that rocks the Mac, then a second knock at 1.35 s.
    private func detectRockingDouble(hold: Double?) -> (taps: Int, wasMoving: Bool) {
        let d = TapDetector()
        if let hold { d.settings.knockRockingHold = hold }
        var taps = 0
        var wasMoving = false
        for i in 0..<2500 {
            let t = Double(i) / 1000
            var a = Vec3(0, 0, -1)
            for k in [(1.0, 0.4), (1.35, 0.2)] where t >= k.0 && t < k.0 + 0.005 {
                a += Vec3(k.1, 0, 0) * exp(-(t - k.0) / 0.002)
            }
            let rocking = t >= 1.0 ? 60 * exp(-(t - 1.0) / 0.15) : 0  // deg/s, from the knock
            d.addGyro(Vec3(0, rocking, 0), at: t)
            wasMoving = wasMoving || d.isMoving
            if d.addAccel(a, at: t) != nil { taps += 1 }
        }
        return (taps, wasMoving)
    }

    func testRockingFromAFirmKnockDoesNotHideTheNextKnock() {
        // From the sensor stream: a 0.409 g knock, "moving" 0.1 s later for
        // 0.4 s, and the second knock of the double was never reported.
        let before = detectRockingDouble(hold: 0)
        XCTAssertTrue(before.wasMoving)
        XCTAssertEqual(before.taps, 1)
        let now = detectRockingDouble(hold: nil)
        XCTAssertFalse(now.wasMoving)
        XCTAssertEqual(now.taps, 2)
    }

    func testKnockCarriesAn80msTraceWithoutChangingItsFeatures() {
        // Rotation that starts 50 ms after the knock: in the trace, not in gyroSum.
        let d = TapDetector()
        var taps: [Tap] = []
        for i in 0..<2000 {
            let t = Double(i) / 1000
            let a = Vec3(t >= 1.0 && t < 1.005 ? 0.3 : 0, 0, -1)
            let late = t >= 1.05 && t < 1.07 ? Vec3(0, 30, 0) : .zero
            d.addGyro(late, at: t)
            if let tap = d.addAccel(a, at: t) { taps.append(tap) }
        }
        XCTAssertEqual(taps.count, 1)
        let tap = try! XCTUnwrap(taps.first)
        XCTAssertEqual(tap.trace?.count, Tap.traceCount)
        XCTAssertLessThan(tap.gyroSum.magnitude, 1e-6)
        let gyroInLastSlice = Array(tap.trace![(Tap.traceCount - 3)...])
        XCTAssertGreaterThan(gyroInLastSlice[1], 5)
        XCTAssertEqual(tap.traceFeatures.count, Tap.traceCount)
    }

    func testIgnoresKnocksWhileMoving() {
        let d = TapDetector()
        var count = 0
        for i in 0..<2000 {
            let t = Double(i) / 1000
            d.addGyro(Vec3(0, 0, 40), at: t)  // rotating the laptop
            let a = Vec3(t == 1.0 ? 0.5 : 0, 0, -1)
            if d.addAccel(a, at: t) != nil { count += 1 }
        }
        XCTAssertEqual(count, 0)
    }

    // MARK: Side model

    func testSideModelSeparatesSides() {
        var seed: UInt64 = 7
        func jitter() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return (Double(seed >> 33) / Double(1 << 31) - 0.5) * 0.3
        }
        func sample(_ sign: Double) -> [Double] {
            (0..<12).map { i in (i % 3 == 1 ? sign : 0.2) + jitter() }
        }
        let left = (0..<6).map { _ in sample(1) }
        let right = (0..<6).map { _ in sample(-1) }
        let model = try! XCTUnwrap(SideModel.train(left: left, right: right))
        XCTAssertEqual(model.accuracy, 1)
        XCTAssertGreaterThan(model.score(sample(1)), 0)
        XCTAssertLessThan(model.score(sample(-1)), 0)
    }

    /// Mirrors the real hardware: one strong axis, eleven noisy ones, few knocks.
    func testSideModelIgnoresNoisyFeatures() {
        var seed: UInt64 = 99
        func noise(_ scale: Double) -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return (Double(seed >> 33) / Double(1 << 31) - 0.5) * 2 * scale
        }
        func sample(_ sign: Double) -> [Double] {
            (0..<12).map { i in i == 3 ? sign * 0.45 + noise(0.35) : noise(0.9) }
        }
        let left = (0..<8).map { _ in sample(1) }
        let right = (0..<8).map { _ in sample(-1) }
        let model = try! XCTUnwrap(SideModel.train(left: left, right: right))
        XCTAssertTrue(model.activeFeatures.contains(3))
        XCTAssertLessThanOrEqual(model.activeFeatures.count, SideModel.maxFeatures)
        var correct = 0
        for _ in 0..<200 {
            if model.score(sample(1)) > 0 { correct += 1 }
            if model.score(sample(-1)) < 0 { correct += 1 }
        }
        XCTAssertGreaterThan(Double(correct) / 400, 0.85)
    }

    func testSideModelNeedsBothSides() {
        XCTAssertNil(SideModel.train(left: [[1, 2]], right: []))
    }

    // MARK: Protocol

    func testMessageRoundTripThroughLineBuffer() {
        let message = DaemonMessage(kind: .tap, tap: tap(at: 12.5))
        let data = LineCodec.encode(message)!
        var buffer = LineBuffer()
        XCTAssertTrue(buffer.append(data.prefix(10)).isEmpty)
        let lines = buffer.append(data.dropFirst(10) + LineCodec.encode(ClientMessage(kind: .config, threshold: 0.1))!)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(LineCodec.decode(DaemonMessage.self, from: lines[0]), message)
        XCTAssertEqual(LineCodec.decode(ClientMessage.self, from: lines[1])?.threshold, 0.1)
    }

    func testAppFromBeforeTheSensorCouldCloseStillGetsKnocks() {
        let old = LineCodec.decode(ClientMessage.self, from: Data(#"{"kind":"config","threshold":0.05}"#.utf8))
        XCTAssertEqual(old, ClientMessage(kind: .config, threshold: 0.05))
        XCTAssertNil(old?.listening)              // the service takes that as yes
    }
}
