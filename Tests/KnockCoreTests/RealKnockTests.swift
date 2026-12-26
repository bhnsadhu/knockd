import Foundation
import Testing
@testable import KnockCore

/// 40 real knocks from two teaching sessions on one Mac, 13 hours apart, ten a
/// side in each. A row is one knock's `Tap.features`: acceleration and rotation
/// as directions, first and at the peak. They were taught before knocks had a
/// trace, so the side is read from two values here, not three.
///
/// Teaching asks again when a knock looks like it came from the other side, so
/// these are the clearer ones.
enum RealKnocks {
    typealias Session = (left: [[Double]], right: [[Double]])

    static let sessions: [Session] = [(rows("""
        -0.480 0.020 0.877 0.938 -0.339 0.072 0.682 -0.404 0.610 0.875 -0.477 -0.085
        -0.378 0.035 0.925 -0.074 -0.909 -0.411 0.610 -0.293 0.736 0.865 -0.487 -0.122
        -0.311 -0.203 0.928 -0.897 0.322 0.304 -0.136 0.317 -0.939 -0.967 0.164 0.197
        -0.470 -0.036 0.882 -0.821 -0.569 0.042 0.533 -0.326 0.781 0.566 -0.814 -0.128
        -0.348 0.013 0.937 -0.869 -0.486 0.091 0.494 -0.274 0.825 0.663 -0.743 -0.095
        -0.467 0.093 0.879 -0.959 0.242 0.149 0.626 -0.326 0.709 0.833 -0.540 -0.119
        -0.256 -0.020 0.966 -0.873 0.468 0.138 -0.527 0.181 -0.830 -0.886 0.438 0.148
        -0.343 -0.005 0.939 -0.755 0.649 0.098 0.572 -0.360 0.737 0.893 -0.435 -0.114
        -0.581 0.283 0.763 -0.718 0.655 0.237 0.738 -0.188 0.648 0.924 -0.381 -0.044
        -0.396 0.146 0.906 -0.931 0.352 0.095 -0.507 0.112 -0.855 -0.903 0.408 0.132
        """), rows("""
        0.355 -0.169 0.919 0.746 0.666 -0.014 0.353 -0.181 0.918 0.812 0.572 0.117
        0.371 -0.247 0.895 0.774 0.618 0.136 0.325 -0.242 0.914 0.830 0.544 0.123
        0.343 -0.098 0.934 0.679 0.734 0.017 0.360 -0.139 0.923 0.874 0.480 0.075
        0.442 -0.073 0.894 0.696 0.708 0.117 0.309 -0.176 0.935 0.824 0.553 0.124
        0.372 -0.096 0.923 -0.918 -0.290 -0.270 -0.952 0.052 -0.302 0.850 0.525 0.047
        0.480 0.249 0.841 -0.987 -0.151 -0.051 0.259 0.245 -0.934 -0.987 -0.150 -0.055
        0.601 0.558 0.572 0.044 0.992 -0.115 -0.649 -0.312 0.693 0.890 0.456 -0.002
        0.388 0.587 0.710 -0.288 0.942 -0.175 -0.696 -0.339 0.633 0.864 0.504 -0.016
        0.055 0.091 -0.994 -0.957 -0.288 -0.038 0.025 0.078 -0.997 0.930 -0.367 -0.014
        -0.014 0.094 0.996 -0.975 -0.186 0.118 -0.018 0.113 -0.993 0.983 -0.174 -0.054
        """)), (rows("""
        -0.031 0.006 -0.999 -0.997 -0.050 -0.060 -0.030 0.012 -0.999 -0.999 -0.022 -0.037
        0.006 0.101 0.995 -0.995 0.101 0.012 -0.058 0.050 -0.997 -0.971 0.237 -0.020
        0.167 -0.051 0.985 -0.979 0.202 -0.010 -0.024 0.045 -0.999 -0.908 0.418 0.008
        -0.055 0.052 -0.997 -0.949 -0.021 -0.316 -0.040 0.056 -0.998 -0.954 0.295 0.060
        -0.009 0.090 0.996 -0.994 0.082 -0.066 -0.077 0.117 -0.990 -0.985 0.166 -0.053
        0.010 0.062 0.998 -0.999 -0.003 0.043 -0.058 0.041 -0.997 -0.965 0.261 0.005
        0.044 0.134 0.990 -0.981 0.189 0.041 -0.051 0.062 -0.997 -0.945 0.326 0.000
        0.148 0.008 0.989 -0.978 0.208 0.011 -0.021 0.035 -0.999 -0.934 0.358 -0.008
        -0.039 0.063 -0.997 -0.996 0.042 -0.077 -0.033 0.053 -0.998 -0.990 0.128 0.060
        0.028 0.055 0.998 -0.998 0.027 0.064 -0.051 0.055 -0.997 -0.979 0.204 -0.001
        """), rows("""
        -0.015 0.019 -1.000 -0.940 -0.326 0.102 -0.027 0.031 -0.999 -0.996 -0.088 -0.004
        -0.113 0.087 0.990 -0.923 -0.385 0.020 -0.025 0.047 -0.999 -0.767 -0.642 0.011
        -0.011 0.069 -0.998 -0.827 -0.538 -0.162 -0.024 0.072 -0.997 -1.000 -0.001 -0.009
        -0.016 0.054 0.998 -0.952 -0.296 0.081 0.011 0.057 -0.998 -1.000 0.025 0.018
        0.010 0.003 1.000 -0.966 -0.259 -0.007 0.008 0.054 -0.998 -0.887 -0.461 0.018
        0.062 -0.015 -0.998 -0.952 -0.303 -0.041 0.019 0.012 -1.000 -0.993 -0.115 -0.006
        -0.071 0.036 0.997 -0.964 -0.262 0.052 -0.027 0.044 -0.999 -0.929 -0.369 -0.026
        -0.057 0.015 0.998 -0.895 -0.444 0.035 0.015 0.046 -0.999 -0.761 -0.648 -0.003
        -0.060 0.017 0.998 -0.968 -0.245 0.056 -0.029 0.051 -0.998 0.948 0.319 0.019
        -0.072 0.093 0.993 -0.911 -0.413 0.006 -0.021 0.058 -0.998 -0.896 -0.445 0.000
        """))]

    private static func rows(_ text: String) -> [[Double]] {
        text.split(separator: "\n").map { $0.split(separator: " ").compactMap { Double($0) } }
    }
}

struct RealKnockTests {
    private struct Result: Equatable {
        /// Knocks read as the side they were on, of 40.
        var sides = 0
        /// The same knocks taken two at a time, as a double: 20 of them. As in the
        /// app, both must read the same side and be at least 80% sure together.
        var ranRight = 0, ranWrong = 0
    }

    /// Teaches on each session and reads the other. `score` is above 0 for left.
    private func teachOnOneReadTheOther(
        _ teach: (RealKnocks.Session) throws -> ([Double]) -> Double
    ) throws -> Result {
        let sure = log(0.8 / 0.2)
        var result = Result()
        for (taught, other) in [(0, 1), (1, 0)] {
            let score = try teach(RealKnocks.sessions[taught])
            for (rows, sign) in [(RealKnocks.sessions[other].left, 1.0), (RealKnocks.sessions[other].right, -1.0)] {
                let scores = rows.map { score($0) * sign }
                result.sides += scores.filter { $0 > 0 }.count
                for i in stride(from: 0, to: scores.count, by: 2) {
                    let pair = scores[i...(i + 1)], sum = pair.reduce(0, +)
                    if pair.allSatisfy({ $0 > 0 }), sum >= sure { result.ranRight += 1 }
                    if pair.allSatisfy({ $0 < 0 }), sum <= -sure { result.ranWrong += 1 }
                }
            }
        }
        return result
    }

    @Test func howTheMacTipsCarriesOverToAnotherSession() throws {
        let result = try teachOnOneReadTheOther { taught in
            let model = try #require(SideModel.train(savedLeft: taught.left, savedRight: taught.right))
            #expect(model.accuracy >= 0.9)
            return { model.score(Tap.sideFeatures(of: $0)) }
        }
        #expect(result == Result(sides: 34, ranRight: 14, ranWrong: 0))
    }

    /// What it replaced: the directions themselves. Where it was taught it looks
    /// just as good; anywhere else it does worse than a coin.
    @Test func whichWayItTurnsDoesNot() throws {
        let result = try teachOnOneReadTheOther { taught in
            let model = try #require(SideModel.train(left: taught.left, right: taught.right))
            #expect(model.accuracy >= 0.9)
            return { model.score($0) }
        }
        #expect(result == Result(sides: 16, ranRight: 4, ranWrong: 5))
    }

    /// Nine of the 40 peaked turning the opposite way to the knock as a whole, but
    /// around nearly the same line.
    @Test func aKnockSwingsBackAroundTheSameLine() {
        let knocks = RealKnocks.sessions.flatMap { $0.left + $0.right }
        func angle(_ row: [Double], _ i: Int) -> Double { atan2(row[i + 1], row[i]) * 180 / .pi }
        let turnedBack = knocks.filter { zip($0[3..<6], $0[9..<12]).reduce(0) { $0 + $1.0 * $1.1 } < 0 }
        let sameLine = knocks.filter {
            let apart = abs(angle($0, 3) - angle($0, 9)).truncatingRemainder(dividingBy: 180)
            return min(apart, 180 - apart) <= 20
        }
        #expect(knocks.count == 40)
        #expect(turnedBack.count == 9)
        #expect(sameLine.count == 32)
    }
}
