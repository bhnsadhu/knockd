import Foundation
import Testing
@testable import KnockCore
@testable import KnockdApp

/// One evening and night on a Mac someone was using, from Knockd's own log: ten
/// doubles taught, two more knocked on purpose, then ten hours of bumps. Nine of
/// those opened a new message by themselves, until Knockd was switched off.
///
/// A line is one burst. Each hit in it is seconds since the first, strength in
/// g, and `Tap.sideFeatures`.
enum RealEvening {
    /// Taught left, right, left, right... and then two on the left.
    static let doubles = bursts("""
        0.00 0.079 -0.89 +0.30 +0.08 | 0.34 0.071 -0.80 -0.38 -0.78
        0.00 0.076 +0.45 +0.54 +0.59 | 0.36 0.064 +0.66 +0.98 +0.81
        0.00 0.060 -0.86 -0.54 -0.58 | 0.30 0.067 -0.79 -0.55 -0.67
        0.00 0.072 +0.20 -0.31 +0.46 | 0.35 0.059 +0.40 +0.70 +0.49
        0.00 0.061 -0.84 -0.58 -0.39 | 0.29 0.053 -0.94 -0.55 -0.75
        0.00 0.063 +0.44 -0.13 +0.57 | 0.39 0.064 +0.52 +0.93 +0.71
        0.00 0.067 -0.95 -0.65 -0.47 | 0.31 0.052 -0.59 -0.40 -0.50
        0.00 0.069 +0.27 -0.31 +0.50 | 0.30 0.041 +0.19 -0.11 +0.40
        0.00 0.060 -0.71 -0.62 -0.47 | 0.31 0.048 -0.77 -0.53 -0.67
        0.00 0.040 -0.03 -0.16 -0.03 | 0.35 0.043 +0.45 +0.36 +0.57
        0.00 0.088 -0.76 -0.43 -0.61 | 0.33 0.083 -0.93 -0.59 -0.75
        0.00 0.056 -0.77 -0.60 -0.51 | 0.36 0.042 -0.63 -0.40 -0.64
        """)

    /// Every burst of two or more hits after that.
    static let bumps = bursts("""
        0.00 0.246 -0.00 -0.00 -0.00 | 0.13 0.190 +0.00 +0.00 +0.00
        0.00 0.023 +0.41 -0.41 -0.30 | 0.25 0.012 +0.56 -0.66 -0.39
        0.00 0.053 -0.72 +0.18 -0.32 | 0.27 0.012 +0.37 +0.38 +0.35
        0.00 0.022 -0.87 -0.63 -0.59 | 0.38 0.013 -0.09 -0.74 -0.39 | 0.86 0.018 +0.11 +0.80 -0.13
        0.00 0.065 -0.80 +0.65 +0.08 | 0.44 0.020 -0.05 +0.36 +0.23
        0.00 0.081 -0.19 +0.34 -0.30 | 0.29 0.028 -0.13 -0.05 +0.38
        0.00 0.040 -0.71 -0.54 +0.10 | 0.17 0.029 -0.04 -0.32 +0.13 | 0.30 0.033 -0.77 -0.22 -0.64 | 0.83 0.435 +0.75 -0.68 -0.17
        0.00 0.031 -0.78 -0.76 -0.81 | 0.16 0.024 +0.06 +0.25 -0.34 | 0.30 0.030 +0.04 +0.16 +0.07
        0.00 0.026 +0.19 +0.38 +0.18 | 0.32 0.021 +0.20 -0.29 +0.09 | 0.63 0.019 -0.29 -0.71 -0.57 | 0.89 0.021 -0.18 -0.34 -0.23
        0.00 0.026 -0.44 -0.22 +0.61 | 0.23 0.428 -0.03 +0.01 -0.02
        0.00 0.047 -0.01 -0.48 -0.10 | 0.14 0.028 -0.00 +0.10 +0.00 | 0.30 0.035 +0.02 -0.01 +0.03 | 0.53 0.042 -0.12 -0.43 -0.07
        0.00 0.031 -0.28 -0.25 -0.44 | 0.25 0.021 +0.13 +0.01 +0.15
        0.00 0.042 -0.43 +0.15 -0.37 | 0.17 0.036 -0.38 -0.11 -0.08 | 0.38 0.026 +0.29 +0.04 +0.36
        0.00 0.022 -0.04 +0.35 +0.35 | 0.25 0.019 +0.01 +0.08 +0.27 | 0.51 0.030 -0.60 -0.40 +0.08
        0.00 0.034 -0.05 -0.39 -0.23 | 0.13 0.038 -0.62 +0.17 -0.20
        0.00 0.021 +0.02 -0.03 +0.03 | 0.30 0.039 -0.45 -0.19 -0.32
        0.00 0.029 -0.51 -0.82 +0.15 | 0.25 0.019 -0.58 -0.63 -0.50
        0.00 0.028 -0.67 -0.57 -0.62 | 0.25 0.016 -0.41 +0.97 -0.29 | 0.54 0.017 -0.98 -0.77 -0.74
        0.00 0.044 +0.58 -0.00 +0.01 | 0.13 0.027 -0.92 +0.16 -0.33 | 0.30 0.044 -0.56 +0.41 +0.14
        0.00 0.022 +0.11 -0.31 +0.08 | 0.25 0.037 +0.32 +0.64 +0.14
        0.00 0.249 -0.02 -0.01 +0.03 | 0.21 0.104 +0.01 -0.01 +0.04
        0.00 0.025 -0.89 +0.26 -0.20 | 0.24 0.027 -0.51 -0.95 -0.38
        0.00 0.027 -0.64 -0.14 +0.08 | 0.54 0.013 -0.20 -0.25 -0.02
        0.00 0.028 +0.93 -0.50 -0.05 | 0.13 0.032 +0.35 +0.10 -0.13 | 0.28 0.025 -0.07 -0.41 +0.46 | 0.52 0.015 +0.08 +0.24 -0.06
        0.00 0.036 +0.59 -0.65 -0.54 | 0.26 0.129 -0.52 -0.88 -0.77
        0.00 0.026 -0.86 +0.62 +0.34 | 0.26 0.015 -0.06 +0.11 +0.08 | 0.47 0.028 -0.17 -0.25 -0.49 | 0.72 0.016 -0.05 -0.71 -0.18
        0.00 0.033 -0.25 +0.99 -0.63 | 0.25 0.012 -0.30 +0.46 -0.26 | 0.52 0.020 +0.19 -0.16 -0.12 | 0.79 0.016 +0.38 -0.24 -0.33
        0.00 0.033 -0.22 -0.83 -0.26 | 0.18 0.025 -0.10 -0.50 -0.17 | 0.42 0.024 +0.60 +0.54 +0.78
        0.00 0.014 -0.55 -0.44 -0.49 | 0.42 0.030 +0.06 +0.04 +0.06
        0.00 0.053 -0.20 -0.24 -0.17 | 0.26 0.221 -0.74 -0.01 +0.27
        0.00 0.034 +0.25 +0.44 +0.45 | 0.16 0.030 +0.26 +0.36 +0.25 | 0.41 0.018 +0.16 +0.22 +0.31
        0.00 0.023 -0.12 +0.19 +0.07 | 0.25 0.019 -0.16 +0.48 +0.26
        0.00 0.027 +0.01 -0.66 -0.18 | 0.13 0.023 -0.35 -0.04 -0.60
        0.00 0.085 -0.00 +0.00 +0.00 | 0.13 0.183 +0.00 +0.00 +0.00
        0.00 0.110 -0.83 -0.80 -0.81 | 0.25 0.022 -0.23 -0.56 -0.11
        0.00 0.022 +0.02 +0.84 -0.00 | 0.32 0.015 -0.42 -0.30 -0.33 | 0.58 0.012 -0.05 +0.15 -0.07
        0.00 0.026 +0.41 +0.58 +0.57 | 0.25 0.017 -0.87 -0.88 -0.55 | 0.50 0.415 +0.00 +0.00 -0.00
        0.00 0.123 -0.04 +0.69 +0.61 | 0.14 0.063 +0.49 +0.58 +0.64 | 0.49 0.026 +0.99 +0.62 +0.76
        0.00 0.024 -0.26 -0.47 +0.33 | 0.47 0.066 -0.82 +0.45 +0.59
        0.00 0.029 +0.55 +0.70 +0.25 | 0.37 0.016 +0.46 +0.68 -0.08
        0.00 0.036 +0.06 -0.03 -0.11 | 0.28 0.039 +0.28 +0.10 -0.54
        0.00 0.025 +0.66 -0.32 +0.70 | 0.41 0.082 -0.59 +0.38 +0.29 | 0.69 0.020 +0.67 +0.54 +0.73
        0.00 0.025 +0.14 -0.35 +0.21 | 0.27 0.022 +0.43 +0.53 +0.43
        0.00 0.029 +0.67 +0.67 +0.72 | 0.25 0.031 +0.25 +0.32 +0.02
        0.00 0.024 +0.22 +0.71 +0.60 | 0.23 0.026 +0.31 +0.32 +0.37
        0.00 0.027 +0.52 +0.58 +0.52 | 0.27 0.018 +0.46 -0.11 +0.02 | 0.64 0.024 +0.28 +0.57 -0.06 | 1.04 0.023 +0.35 -0.33 +0.59
        0.00 0.024 +0.27 -0.28 +0.52 | 0.19 0.046 -0.11 -0.05 -0.34
        0.00 0.032 +0.66 +0.76 +0.20 | 0.15 0.024 +0.34 +0.70 +0.23 | 0.44 0.018 +0.58 +0.12 +0.42 | 0.72 0.025 +0.40 +0.38 +0.23 | 0.86 0.031 +0.18 +0.35 +0.35
        0.00 0.040 -0.65 -0.12 -0.26 | 0.41 0.049 +0.38 +0.23 +0.45
        0.00 0.051 -0.75 -0.40 +0.14 | 0.13 0.032 +0.62 +0.59 +0.85
        0.00 0.028 +0.76 +0.69 +0.62 | 0.30 0.017 +0.64 +0.75 +0.60
        0.00 0.031 +0.46 +0.76 +0.58 | 0.27 0.018 -0.19 -0.01 -0.09
        0.00 0.029 +0.13 +0.35 -0.04 | 0.26 0.017 -0.13 +0.29 -0.22 | 0.53 0.014 -0.01 -0.22 -0.18
        0.00 0.033 +0.87 +0.60 +0.80 | 0.28 0.014 +0.30 +0.87 +0.13
        0.00 0.046 +0.29 -0.16 -0.13 | 0.12 0.085 +0.44 +0.02 +0.10
        0.00 0.026 +0.11 +0.65 +0.34 | 0.15 0.023 +0.50 +0.69 -0.16
        0.00 0.022 +0.57 +0.81 +0.75 | 0.25 0.020 +0.03 -0.25 +0.16
        0.00 0.220 -0.00 -0.00 -0.00 | 0.46 0.063 +0.15 +0.41 +0.47
        0.00 0.028 +0.03 +0.50 -0.26 | 0.27 0.028 +0.01 +0.05 +0.20
        0.00 0.023 +0.67 +0.91 +0.78 | 0.30 0.015 +0.54 +0.48 +0.31
        0.00 0.023 +0.81 +0.08 -0.06 | 0.12 0.029 +0.75 -0.25 +0.90
        0.00 0.028 +0.56 +0.63 +0.65 | 0.20 0.036 +0.36 +0.70 +0.43
        0.00 0.019 +0.74 -0.33 -0.26 | 0.26 0.027 +0.22 +0.45 -0.14
        0.00 0.045 -0.24 -0.23 -0.34 | 0.30 0.112 +0.67 +0.35 +0.41
        0.00 0.229 -0.00 -0.00 +0.00 | 0.13 0.141 -0.00 -0.00 -0.00 | 0.57 0.191 -0.00 -0.00 -0.00 | 0.69 0.108 +0.00 +0.00 +0.00
        """)

    static let taught = Array(doubles.prefix(10))
    /// What teaching saved from them.
    static let strength = 0.063, maxGap = 0.548

    static func side(ofDouble i: Int) -> Side { i < 10 && i % 2 == 1 ? .right : .left }

    struct Hit {
        var after: Double
        var strength: Double
        var tips: [Double]

        /// A knock that tips the Mac by exactly `tips`.
        func tap(from start: Double) -> Tap {
            func turn(_ tip: Double) -> Vec3 {
                let angle = asin(tip) / 2  // pitch and roll of one unit turn, for 2 x pitch x roll = tip
                return Vec3(cos(angle), sin(angle), 0)
            }
            var trace = [Double](repeating: 0, count: Tap.traceCount)
            let rotation = Tap.traceCount / 2
            trace.replaceSubrange(rotation..<(rotation + 3), with: turn(tips[2]).array)
            return Tap(time: start + after, magnitude: strength, accelFirst: Vec3(0, 0, 1), accelPeak: Vec3(0, 0, 1),
                       gyroSum: turn(tips[0]), gyroPeak: turn(tips[1]), trace: trace)
        }
    }

    private static func bursts(_ text: String) -> [[Hit]] {
        text.split(separator: "\n").map { line in
            line.split(separator: "|").map { hit in
                let v = hit.split(separator: " ").compactMap { Double($0) }
                return Hit(after: v[0], strength: v[1], tips: Array(v[2...4]))
            }
        }
    }
}

@MainActor
struct RealEveningTests {
    /// An app that learned that evening's knock, and which side's action each
    /// burst runs in it.
    private func replay(_ bursts: [[RealEvening.Hit]]) -> [Side?] {
        func knocks(_ side: Side) -> [Tap] {
            RealEvening.taught.indices.filter { RealEvening.side(ofDouble: $0) == side }
                .flatMap { RealEvening.taught[$0].map { $0.tap(from: 0) } }
        }
        var config = AppConfig()
        config.playSound = false
        config.sideModel = SideModel.train(left: knocks(.left), right: knocks(.right))
        config.knockStrength = RealEvening.strength
        config.maxGap = RealEvening.maxGap
        config.triggers[TriggerSlot.left.rawValue] = TriggerAction(kind: .open, value: "left")
        config.triggers[TriggerSlot.right.rawValue] = TriggerAction(kind: .open, value: "right")
        var ran: Side?
        let model = AppModel(config: config, startServices: false, saveConfiguration: { _ in }, runAction: { action, done in
            ran = Side(rawValue: action.value)
            done(nil)
        })
        model.connected = true
        model.status = SensorStatus(level: 0, noise: 0, threshold: 0.02, accelRate: 800, gyroRate: 800, moving: false, sensorOK: true)
        return bursts.enumerated().map { i, burst in
            ran = nil
            let start = Double(i + 1) * 20
            burst.forEach { model.handleTap($0.tap(from: start)) }
            model.tick(now: start + (burst.last?.after ?? 0) + 1)
            return ran
        }
    }

    @Test func noneOfTheBumpsRunsAnything() {
        #expect(RealEvening.bumps.count == 65)
        #expect(replay(RealEvening.bumps).compactMap { $0 }.isEmpty)
    }

    /// All but the softest, which was two thirds as hard as the rest.
    @Test func doublesKnockedOnPurposeRunTheirSide() {
        let ran = replay(RealEvening.doubles)
        #expect(ran.indices.filter { ran[$0] != RealEvening.side(ofDouble: $0) } == [9])
        #expect(ran[9] == nil)
    }

    /// The next evening's bumps won't be these exact ones. Each is replayed 100
    /// times a little harder or softer, faster or slower, and tipping a little
    /// differently. Before the rules this file is about, 13 of 65 ran an action.
    @Test func bumpsLikeThoseRarelyRunAnything() {
        var state: UInt64 = 7
        func random() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return (Double(state >> 33) + 1) / Double(1 << 31)
        }
        func about(_ value: Double, give: Double) -> Double {
            value + give * (-2 * log(min(random(), 1))).squareRoot() * cos(2 * .pi * random())
        }
        let rounds = 100
        let bumps = (0..<rounds).flatMap { _ in
            RealEvening.bumps.map { burst in
                let harder = about(0, give: 0.22)
                var after = 0.0
                return burst.indices.map { i in
                    if i > 0 { after += max(0.12, about(burst[i].after - burst[i - 1].after, give: 0.04)) }
                    return RealEvening.Hit(after: after, strength: burst[i].strength * exp(harder + about(0, give: 0.15)),
                                           tips: burst[i].tips.map { max(-1, min(1, about($0, give: 0.15))) })
                }
            }
        }
        let ran = Double(replay(bumps).compactMap { $0 }.count) / Double(rounds)
        #expect(ran <= 1, "\(ran) of 65 ran an action")
    }
}
