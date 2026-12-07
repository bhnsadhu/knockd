import Foundation

/// Turns a raw accelerometer + gyroscope stream into individual knocks.
///
/// Gravity and slow motion are removed with a one-pole high-pass filter. A knock
/// starts when the filtered acceleration crosses the threshold (or a multiple of
/// the running noise floor, whichever is higher), is measured over a short
/// window, and is followed by a refractory period so its ringing isn't counted
/// twice. Detection pauses while the Mac is being rotated or carried.
public final class TapDetector {
    /// Increment when detector behavior changes so the app can recognize an outdated service.
    public static let revision = 4

    public struct Settings: Sendable {
        /// Minimum knock strength, in g.
        public var threshold: Double = 0.05
        /// A knock must also exceed this multiple of the noise floor.
        public var noiseFactor: Double = 5
        /// How long one knock is measured for, in seconds.
        public var window: Double = 0.03
        /// Time after a knock starts before another can start, in seconds.
        public var refractory: Double = 0.12
        /// High-pass filter time constant for acceleration, in seconds.
        public var highPassTau: Double = 0.05
        /// A second or third knock follows soon after the first, so from
        /// `followUpDelay` to `followUpWindow` seconds after a knock the bar drops
        /// to `followUpFactor` of normal. Soft follow-up knocks then still count,
        /// and a lone bump still doesn't. The delay skips the chassis ringing
        /// that follows every knock (it fades within about 0.2 s), which would
        /// otherwise count as extra knocks.
        public var followUpDelay: Double = 0.25
        /// Ringing: right after a knock the chassis keeps shaking, weakly. A knock
        /// within `ringingWindow` seconds that is under `ringingRatio` (20%) of the
        /// previous knock's strength is that ringing, not a new knock.
        public var ringingWindow: Double = 0.5
        public var ringingRatio: Double = 0.2
        public var followUpWindow: Double = 0.7
        public var followUpFactor: Double = 0.5
        /// Sustained rotation above this (deg/s) counts as the Mac being moved.
        public var moveThreshold: Double = 8
        /// A firm knock rocks the Mac for a moment, which looked like the Mac
        /// being moved and hid the next knock. That rocking is the knock, so
        /// rotation is left out of motion sensing this long after a knock starts.
        public var knockRockingHold: Double = 0.5

        public init() {}
    }

    public var settings = Settings()
    /// Running noise floor of the filtered acceleration, in g.
    public private(set) var noise: Double = 0.005
    /// Recent peak of the filtered acceleration (decays), in g. For meters.
    public private(set) var level: Double = 0
    public private(set) var isMoving = false

    public var effectiveThreshold: Double { max(settings.threshold, noise * settings.noiseFactor) }

    /// Easier bar for knocks that follow one that just landed.
    private func threshold(at t: Double) -> Double {
        guard t >= followUpFrom && t < followUpUntil else { return effectiveThreshold }
        return max(settings.threshold * settings.followUpFactor, noise * settings.noiseFactor * 0.6)
    }

    private var accelLP: Vec3?
    private var gyroLP: Vec3?
    private var gyroHP = Vec3.zero
    private var lastAccelTime: Double?
    private var lastGyroTime: Double?
    private var current: Tap?
    private var tapStart = 0.0
    private var gyroPeakMagnitude = 0.0
    private var refractoryUntil = -Double.infinity
    private var movingUntil = -Double.infinity
    private var rockingUntil = -Double.infinity
    private var lastKnock: (start: Double, magnitude: Double)?
    private var followUpFrom = Double.infinity
    private var followUpUntil = -Double.infinity
    private var readyForImpact = true
    private var quietSince: Double?
    private var vibrationEnvelope = 0.0

    public init() {}

    private static func step(_ dt: Double) -> Double { min(max(dt, 0.0001), 0.05) }

    public func addGyro(_ g: Vec3, at t: Double) {
        let dt = Self.step(t - (lastGyroTime ?? t))
        lastGyroTime = t
        guard var lp = gyroLP else {
            gyroLP = g
            return
        }
        if current == nil && t >= rockingUntil {
            lp += (g - lp) * (dt / (0.2 + dt))
            gyroLP = lp
        }
        gyroHP = g - lp

        isMoving = lp.magnitude > settings.moveThreshold
        if isMoving { movingUntil = t + 0.5 }

        if var tap = current {
            tap.gyroSum += gyroHP
            if gyroHP.magnitude > gyroPeakMagnitude {
                gyroPeakMagnitude = gyroHP.magnitude
                tap.gyroPeak = gyroHP
            }
            current = tap
        }
    }

    /// Feed one accelerometer sample. Returns a knock once its window has closed.
    public func addAccel(_ a: Vec3, at t: Double) -> Tap? {
        let dt = Self.step(t - (lastAccelTime ?? t))
        lastAccelTime = t
        guard var lp = accelLP else {
            accelLP = a
            return nil
        }
        if current == nil {
            lp += (a - lp) * (dt / (settings.highPassTau + dt))
            accelLP = lp
        }
        let hp = a - lp
        let m = hp.magnitude
        level = max(m, level * exp(-dt / 0.15))
        let previousEnvelope = vibrationEnvelope * exp(-dt / 0.15)
        vibrationEnvelope = max(m, previousEnvelope)

        if var tap = current {
            if m > tap.magnitude {
                tap.magnitude = m
                tap.accelPeak = hp
            }
            current = tap
            if t - tapStart >= settings.window {
                current = nil
                refractoryUntil = tapStart + settings.refractory
                if let last = lastKnock, tapStart - last.start < settings.ringingWindow,
                   tap.magnitude < last.magnitude * settings.ringingRatio {
                    return nil  // ringing from the previous knock
                }
                lastKnock = (tapStart, tap.magnitude)
                followUpFrom = tapStart + settings.followUpDelay
                followUpUntil = tapStart + settings.followUpWindow
                return tap
            }
            return nil
        }

        let triggerThreshold = threshold(at: t)
        if m < triggerThreshold * 0.6 {
            if quietSince == nil { quietSince = t }
            if t - (quietSince ?? t) >= 0.02 { readyForImpact = true }
        } else {
            quietSince = nil
        }
        guard t >= refractoryUntil else { return nil }
        // Handling the Mac shakes it hard; don't learn that as background noise.
        guard !isMoving && t >= movingUntil else { return nil }
        // Expiring the refractory timer is not a new impact. Require quiet first,
        // or a fresh rise above the decaying vibration envelope. This also lets
        // a deliberate second knock arrive before the chassis has fully settled.
        if m > triggerThreshold && (readyForImpact || m > previousEnvelope * 1.6) {
            readyForImpact = false
            quietSince = nil
            tapStart = t
            rockingUntil = t + settings.knockRockingHold
            gyroPeakMagnitude = gyroHP.magnitude
            current = Tap(time: t, magnitude: m, accelFirst: hp, accelPeak: hp, gyroSum: gyroHP, gyroPeak: gyroHP)
            return nil
        }
        // Track the noise floor, ignoring outliers so knocks don't inflate it.
        if readyForImpact {
            noise += (min(m, noise * 4) - noise) * (dt / (1.0 + dt))
        }
        return nil
    }
}
