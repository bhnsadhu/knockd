import Foundation
import KnockCore

struct Options {
    enum Mode { case serve, probe, taps, detect }
    var mode = Mode.serve
    var interval = 1000
    var threshold: Double?
    var moveThreshold: Double?
    var socketPath = KnockSocket.path
}

final class Daemon {
    static let version = "1.0"

    private let options: Options
    private let sensor: SPUSensor
    private var detector = TapDetector()
    private var server: SocketServer?
    private var rates = (accel: 0.0, gyro: 0.0)
    private var sensorError: String?
    private var timers: [Timer] = []

    init(options: Options) {
        self.options = options
        sensor = SPUSensor(interval: options.interval)
        if let t = options.threshold { detector.settings.threshold = t }
        if let m = options.moveThreshold { detector.settings.moveThreshold = m }
    }

    func run() {
        switch options.mode {
        case .probe: probe()
        case .taps: taps(group: false)
        case .detect: taps(group: true)
        case .serve: serve()
        }
    }

    // MARK: - Terminal modes

    /// Streams raw sensor values once a second, plus the first raw reports in hex.
    private func probe() {
        startSensorOrExit()
        var shown: [SensorKind: Int] = [:]
        var last: [SensorKind: Vec3] = [:]
        var peak = 0.0

        sensor.onRawReport = { kind, bytes in
            guard shown[kind, default: 0] < 2 else { return }
            shown[kind, default: 0] += 1
            print("raw \(kind.rawValue) (\(bytes.count) bytes): " + bytes.map { String(format: "%02x", $0) }.joined(separator: " "))
        }
        sensor.onSample = { [unowned self] kind, v, t in
            last[kind] = v
            _ = self.feed(kind, v, t)
            peak = max(peak, self.detector.level)
        }

        print("Probing the motion sensor. Knock on the palm rests. Ctrl-C to stop.")
        every(1) { [unowned self] in
            self.updateRates()
            let a = last[.accel] ?? .zero
            let g = last[.gyro] ?? .zero
            let line = String(format: "accel %4.0f Hz (%+.3f %+.3f %+.3f) g | gyro %4.0f Hz (%+7.2f %+7.2f %+7.2f) dps | peak %.3f g | noise %.4f g",
                              self.rates.accel, a.x, a.y, a.z, self.rates.gyro, g.x, g.y, g.z, peak, self.detector.noise)
            print(line + (self.detector.isMoving ? " | moving" : ""))
            peak = 0
            self.warnIfSilent()
        }
    }

    /// Without root the sensor opens fine but never reports.
    private var warnedSilent = false
    private func warnIfSilent() {
        guard !warnedSilent, rates.accel == 0, sensor.lastReportTime == 0 else { return }
        warnedSilent = true
        fputs("knockd: no data from the motion sensor" + (getuid() != 0 ? " — run with sudo" : "") + "\n", stderr)
    }

    /// Prints each knock, and with `group`, each finished pattern.
    private func taps(group: Bool) {
        startSensorOrExit()
        var grouper = PatternGrouper()
        sensor.onSample = { [unowned self] kind, v, t in
            guard let tap = self.feed(kind, v, t) else { return }
            print(Self.describe(tap))
            if group, let pattern = grouper.add(tap) { Self.printPattern(pattern) }
        }
        if group {
            every(0.1) {
                if let pattern = grouper.poll(now: Date().timeIntervalSince1970) { Self.printPattern(pattern) }
            }
        }
        every(2) { [unowned self] in
            self.updateRates()
            self.warnIfSilent()
        }
        print(String(format: "Listening for knocks (threshold %.3f g). Ctrl-C to stop.", detector.settings.threshold))
    }

    private static func describe(_ tap: Tap) -> String {
        let a = tap.accelFirst.unit
        let g = tap.gyroSum.unit
        return String(format: "tap %.3f g  accel(%+.2f %+.2f %+.2f)  gyroΣ(%+.2f %+.2f %+.2f)  tips(%@)",
                      tap.magnitude, a.x, a.y, a.z, g.x, g.y, g.z, tips(tap) as NSString)
    }

    /// Left and right knocks have opposite signs here.
    private static func tips(_ tap: Tap) -> String {
        tap.sideFeatures.map { String(format: "%+.2f", $0) }.joined(separator: " ")
    }

    private static func printPattern(_ pattern: KnockPattern) {
        print("→ \(pattern.count) knocks   " + pattern.taps.map { "(\(tips($0)))" }.joined(separator: " "))
    }

    // MARK: - Service mode

    private func serve() {
        let server = SocketServer(path: options.socketPath)
        do {
            try server.start()
        } catch {
            fputs("knockd: cannot listen on \(options.socketPath): \(error)\n", stderr)
            exit(1)
        }
        self.server = server

        server.onConnect = { [unowned self] fd in
            server.send(DaemonMessage(kind: .hello, message: "knockd \(Self.version)",
                                      detectorRevision: TapDetector.revision), to: fd)
            if let e = self.sensorError { server.send(DaemonMessage(kind: .error, message: e), to: fd) }
        }
        server.onDisconnect = { [unowned self] fd in
            // Sending a knock can be what finds the app gone, and the sensor
            // mustn't be closed from inside its own callback.
            DispatchQueue.main.async { self.listeners.remove(fd) }
        }
        server.onMessage = { [unowned self] message, fd in
            guard message.kind == .config else { return }
            if let t = message.threshold, t.isFinite {
                self.detector.settings.threshold = min(max(t, 0.005), 2)
            }
            if message.listening ?? true { self.listeners.insert(fd) } else { self.listeners.remove(fd) }
        }
        sensor.onSample = { [unowned self] kind, v, t in
            guard let tap = self.feed(kind, v, t), server.clientCount > 0 else { return }
            server.broadcast(DaemonMessage(kind: .tap, tap: tap))
        }

        log("ready on \(options.socketPath)")
    }

    /// Apps that want knocks now. The sensor is open only while there is one, so
    /// Knockd switched off costs nothing.
    private var listeners: Set<Int32> = [] {
        didSet {
            guard listeners.isEmpty != oldValue.isEmpty else { return }
            if listeners.isEmpty { stopListening() } else { startListening() }
        }
    }

    private func startListening() {
        // The Mac may have been turned since last time, and an old idea of which
        // way is down would read as a knock.
        let settings = detector.settings
        detector = TapDetector()
        detector.settings = settings

        trySensor()
        every(1) { [unowned self] in self.updateRates() }
        every(0.1) { [unowned self] in
            self.server?.broadcast(DaemonMessage(kind: .status, status: self.currentStatus()))
        }
        every(2) { [unowned self] in self.checkSensor() }
    }

    private func stopListening() {
        timers.forEach { $0.invalidate() }
        timers.removeAll()
        sensor.stop()
        sensorError = nil
        rates = (0, 0)
        log("motion sensor closed: nobody is listening")
    }

    private var quietChecks = 0
    private var hasHeardSensor = false

    /// The sensor goes quiet after the Mac sleeps, and asking it to report again
    /// brings it back. If that stops working for a sensor this process has heard
    /// before, a fresh process gets a fresh start; launchd keeps one running.
    private func checkSensor() {
        guard sensor.isRunning, sensor.quietTime > 2 else {
            if sensor.lastReportTime > 0 { hasHeardSensor = true }
            quietChecks = 0
            return
        }
        if getuid() != 0 {
            // Opens without root but never reports.
            let message = "No data from the motion sensor: knockd must run as root"
            if sensorError != message {
                sensorError = message
                log(message)
                server?.broadcast(DaemonMessage(kind: .error, message: message))
            }
            return
        }
        quietChecks += 1
        if quietChecks > 4, hasHeardSensor {
            log("motion sensor stayed quiet: restarting")
            exit(1)
        }
        sensor.rewake()
    }

    private func trySensor() {
        guard !listeners.isEmpty else { return }
        do {
            try sensor.start()
            sensorError = nil
            log("motion sensor open")
        } catch {
            let message = "\(error)" + (getuid() != 0 ? " (knockd must run as root)" : "")
            if sensorError != message { log(message) }
            sensorError = message
            server?.broadcast(DaemonMessage(kind: .error, message: message))
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.trySensor() }
        }
    }

    private func currentStatus() -> SensorStatus {
        SensorStatus(level: detector.level, noise: detector.noise, threshold: detector.effectiveThreshold,
                     accelRate: rates.accel, gyroRate: rates.gyro, moving: detector.isMoving,
                     sensorOK: sensor.isRunning && sensor.quietTime < 1)
    }

    // MARK: - Helpers

    private func feed(_ kind: SensorKind, _ v: Vec3, _ t: Double) -> Tap? {
        switch kind {
        case .gyro:
            detector.addGyro(v, at: t)
            return nil
        case .accel:
            return detector.addAccel(v, at: t)
        }
    }

    private func startSensorOrExit() {
        do {
            try sensor.start()
        } catch {
            fputs("knockd: \(error)\n", stderr)
            if getuid() != 0 { fputs("Reading the motion sensor needs root. Try: sudo \(CommandLine.arguments[0]) …\n", stderr) }
            exit(1)
        }
    }

    private func updateRates() {
        let counts = sensor.takeCounts()
        rates = (Double(counts[.accel] ?? 0), Double(counts[.gyro] ?? 0))
    }

    private func every(_ seconds: Double, _ block: @escaping () -> Void) {
        let timer = Timer(timeInterval: seconds, repeats: true) { _ in block() }
        RunLoop.main.add(timer, forMode: .common)
        timers.append(timer)
    }

    private func log(_ message: String) {
        fputs("knockd: \(message)\n", stderr)
    }
}
