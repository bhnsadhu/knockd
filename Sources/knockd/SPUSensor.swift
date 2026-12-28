import Foundation
import IOKit
import IOKit.hid
import KnockCore

enum SensorError: Error, CustomStringConvertible {
    case notFound
    case openFailed([String])

    var description: String {
        switch self {
        case .notFound:
            return "No Apple Silicon motion sensor found (AppleSPUHIDDevice, usage page 0xFF00, usage 3/9)."
        case .openFailed(let errors):
            return "Could not open the motion sensor: " + errors.joined(separator: "; ")
        }
    }
}

private final class ReportBox {
    weak var sensor: SPUSensor?
    let kind: SensorKind

    init(sensor: SPUSensor, kind: SensorKind) {
        self.sensor = sensor
        self.kind = kind
    }
}

private func spuReportCallback(
    context: UnsafeMutableRawPointer?, result: IOReturn, sender: UnsafeMutableRawPointer?,
    type: IOHIDReportType, reportID: UInt32, report: UnsafeMutablePointer<UInt8>, length: CFIndex, stamp: UInt64
) {
    guard let context else { return }
    let box = Unmanaged<ReportBox>.fromOpaque(context).takeUnretainedValue()
    box.sensor?.handle(kind: box.kind, report: report, length: length, stamp: stamp)
}

/// Reads the undocumented accelerometer and gyroscope behind Apple Silicon's
/// sensor processor (SPU). Requires root.
///
/// Each sensor is an `AppleSPUHIDDevice` on vendor usage page 0xFF00
/// (usage 3 = accelerometer, 9 = gyroscope). The sensors stay asleep until their
/// `AppleSPUHIDDriver` is told to report. Reports are 22 bytes with three
/// little-endian Int32 values at offsets 6, 10 and 14, scaled by 1/65536.
final class SPUSensor {
    var onSample: ((SensorKind, Vec3, Double) -> Void)?
    var onRawReport: ((SensorKind, [UInt8]) -> Void)?
    private(set) var lastReportTime: Double = 0
    private var startTime: Double = 0

    /// Reports wait in the system's queue until `fetch` runs this mode. Taking each
    /// one as it came woke the service 1,600 times a second, and the waking was
    /// nearly all of the CPU it used.
    private static let mode = CFRunLoopMode("com.knockd.sensor" as CFString)
    /// Seconds between fetches. The queue holds more than 160 ms of reports.
    private static let fetchInterval = 0.02

    private let interval: Int
    private var counts: [SensorKind: Int] = [:]
    private var devices: [IOHIDDevice] = []
    private var services: [io_service_t] = []
    private var boxes: [Unmanaged<ReportBox>] = []
    private var readings: [SensorReading] = []
    private var fetchTimer: Timer?
    private var buffers: [UnsafeMutablePointer<UInt8>] = []

    var isRunning: Bool { !devices.isEmpty }

    /// Seconds since the last report, or since starting if there hasn't been one.
    var quietTime: Double { Date().timeIntervalSince1970 - max(lastReportTime, startTime) }

    /// - Parameter interval: requested report interval in microseconds.
    init(interval: Int) {
        self.interval = interval
    }

    /// Whether this Mac has both sensors. Looking needs no root; listening does.
    static var isPresent: Bool {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSPUHIDDevice"), &iterator) == KERN_SUCCESS else {
            return false
        }
        defer { IOObjectRelease(iterator) }
        var found: Set<SensorKind> = []
        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            if let kind = kind(of: service) { found.insert(kind) }
            IOObjectRelease(service)
        }
        return found == [.accel, .gyro]
    }

    func start() throws {
        guard devices.isEmpty else { return }
        wakeDrivers()
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSPUHIDDevice"), &iterator) == KERN_SUCCESS else {
            throw SensorError.notFound
        }
        defer { IOObjectRelease(iterator) }

        var found = 0
        var errors: [String] = []
        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            guard let kind = Self.kind(of: service) else {
                IOObjectRelease(service)
                continue
            }
            found += 1

            guard let device = IOHIDDeviceCreate(kCFAllocatorDefault, service) else {
                errors.append("\(kind.rawValue): IOHIDDeviceCreate failed")
                IOObjectRelease(service)
                continue
            }
            let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
            guard result == kIOReturnSuccess else {
                errors.append("\(kind.rawValue): IOHIDDeviceOpen 0x\(String(UInt32(bitPattern: result), radix: 16))")
                IOObjectRelease(service)
                continue
            }

            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
            let box = Unmanaged.passRetained(ReportBox(sensor: self, kind: kind))
            IOHIDDeviceRegisterInputReportWithTimeStampCallback(device, buffer, 4096, spuReportCallback, box.toOpaque())
            IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), Self.mode.rawValue)

            devices.append(device)
            services.append(service)
            boxes.append(box)
            buffers.append(buffer)
        }

        if found == 0 { throw SensorError.notFound }
        if devices.isEmpty { throw SensorError.openFailed(errors) }
        startTime = Date().timeIntervalSince1970
        let timer = Timer(timeInterval: Self.fetchInterval, repeats: true) { [weak self] _ in self?.fetch() }
        RunLoop.main.add(timer, forMode: .common)
        fetchTimer = timer
    }

    /// Lets go of the sensor, so its reports stop waking this process.
    /// `start()` opens it again.
    func stop() {
        fetchTimer?.invalidate()
        fetchTimer = nil
        readings.removeAll()
        for (device, buffer) in zip(devices, buffers) {
            IOHIDDeviceRegisterInputReportWithTimeStampCallback(device, buffer, 4096, nil, nil)
            IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), Self.mode.rawValue)
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        devices.removeAll()
        services.forEach { IOObjectRelease($0) }
        services.removeAll()
        boxes.forEach { $0.release() }
        boxes.removeAll()
        buffers.forEach { $0.deallocate() }
        buffers.removeAll()
        counts = [:]
        lastReportTime = 0
    }

    /// Re-sends the "start reporting" properties, e.g. after sleep.
    func rewake() {
        wakeDrivers()
    }

    /// Returns report counts since the last call, then resets them.
    func takeCounts() -> [SensorKind: Int] {
        defer { counts = [:] }
        return counts
    }

    /// Seconds per tick of the clock the sensor stamps its reports with.
    private static let secondsPerTick: Double = {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return Double(base.numer) / Double(base.denom) / 1e9
    }()

    /// Handles every report that has come in since last time, in the order taken.
    private func fetch() {
        while CFRunLoopRunInMode(Self.mode, 0, true) == .handledSource {}
        readings.sortAsTaken()
        for reading in readings { onSample?(reading.kind, reading.value, reading.time) }
        readings.removeAll(keepingCapacity: true)
    }

    fileprivate func handle(kind: SensorKind, report: UnsafeMutablePointer<UInt8>, length: Int, stamp: UInt64) {
        let now = Date().timeIntervalSince1970
        lastReportTime = now
        // Reports are taken 1.24 ms apart and wait for the next fetch. The side is
        // read from a knock's first 15 ms, so go by when each was taken.
        let ticks = mach_absolute_time()
        let taken = stamp > 0 && stamp <= ticks ? stamp : ticks
        counts[kind, default: 0] += 1
        if let onRawReport {
            onRawReport(kind, Array(UnsafeBufferPointer(start: report, count: length)))
        }
        guard length >= 18 else { return }
        let scale = 1.0 / 65536.0
        let v = Vec3(Double(Self.int32(report, 6)) * scale,
                     Double(Self.int32(report, 10)) * scale,
                     Double(Self.int32(report, 14)) * scale)
        readings.append(SensorReading(kind: kind, value: v, tick: taken,
                                      time: now - Double(ticks - taken) * Self.secondsPerTick))
    }

    /// Tells every SPU sensor driver to power up and report. Values must be
    /// 32-bit CFNumbers; this matches the known-working open-source readers.
    private func wakeDrivers() {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleSPUHIDDriver"), &iterator) == KERN_SUCCESS else {
            return
        }
        defer { IOObjectRelease(iterator) }
        let properties: [(String, Int32)] = [
            ("SensorPropertyReportingState", 1),
            ("SensorPropertyPowerState", 1),
            ("ReportInterval", Int32(clamping: interval)),
        ]
        while true {
            let driver = IOIteratorNext(iterator)
            if driver == 0 { break }
            for (key, value) in properties {
                var v = value
                if let number = CFNumberCreate(kCFAllocatorDefault, .sInt32Type, &v) {
                    IORegistryEntrySetCFProperty(driver, key as CFString, number)
                }
            }
            IOObjectRelease(driver)
        }
    }

    private static func kind(of service: io_service_t) -> SensorKind? {
        guard intProperty(service, "PrimaryUsagePage") == 0xFF00 else { return nil }
        switch intProperty(service, "PrimaryUsage") {
        case 3: return .accel
        case 9: return .gyro
        default: return nil
        }
    }

    private static func intProperty(_ entry: io_registry_entry_t, _ key: String) -> Int? {
        guard let value = IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else {
            return nil
        }
        return (value as? NSNumber)?.intValue
    }

    private static func int32(_ p: UnsafeMutablePointer<UInt8>, _ offset: Int) -> Int32 {
        Int32(bitPattern: UInt32(p[offset]) | UInt32(p[offset + 1]) << 8
            | UInt32(p[offset + 2]) << 16 | UInt32(p[offset + 3]) << 24)
    }
}
