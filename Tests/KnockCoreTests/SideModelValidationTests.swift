import Testing
@testable import KnockCore

struct SideModelValidationTests {
    @Test func malformedModelFailsClosed() {
        let model = SideModel(meanLeft: [1, 2], meanRight: [1], variance: [], accuracy: 1, samples: 16)
        #expect(!model.isValid)
        #expect(model.score([1, 2]) == 0)
        #expect(model.activeFeatures.isEmpty)
    }

    @Test func aBumpNearerOneSideCanStillBeLikeNeither() throws {
        // Taught knocks that tip the Mac less on the right than on the left, so one
        // that doesn't tip it at all is nearer to right.
        func tap(_ pitch: Double, _ roll: Double) -> Tap {
            Tap(time: 0, magnitude: 0.1, accelFirst: Vec3(0, 0, 1), accelPeak: Vec3(0, 0, 1),
                gyroSum: Vec3(pitch, roll, 0), gyroPeak: Vec3(pitch, roll, 0))
        }
        let left = [tap(10, -5), tap(10, -4.5), tap(10, -5.5)], right = [tap(10, 2.4), tap(10, 2), tap(10, 2.8)]
        let model = try #require(SideModel.train(left: left, right: right))
        let flat = [tap(10, 0), tap(10, 0)]
        #expect(model.classify(flat).side == .right)
        #expect(model.classify(flat).confidence > 0.95)
        #expect(model.likeness(flat) < 0.4)
        for taught in [left, right] { #expect(abs(model.likeness(taught) - 1) < 0.05) }
        #expect(model.likeness([Tap]()) == 0)
    }

    @Test func invalidTrainingDataIsRejected() {
        #expect(SideModel.train(left: [[Double.nan], [1]], right: [[-1], [-1]]) == nil)
        #expect(SideModel.train(left: [[1, 2], [1]], right: [[-1], [-1]]) == nil)
    }
}
