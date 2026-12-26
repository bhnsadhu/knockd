import Foundation

/// Newline-delimited JSON over a Unix socket between knockd and the app.
public enum KnockSocket {
    public static let path = "/var/run/knockd.sock"
}

public struct SensorStatus: Codable, Equatable, Sendable {
    public var level: Double
    public var noise: Double
    public var threshold: Double
    public var accelRate: Double
    public var gyroRate: Double
    public var moving: Bool
    public var sensorOK: Bool

    public init(level: Double, noise: Double, threshold: Double, accelRate: Double,
                gyroRate: Double, moving: Bool, sensorOK: Bool) {
        self.level = level
        self.noise = noise
        self.threshold = threshold
        self.accelRate = accelRate
        self.gyroRate = gyroRate
        self.moving = moving
        self.sensorOK = sensorOK
    }
}

/// knockd → app
public struct DaemonMessage: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case hello, status, tap, error }
    public var kind: Kind
    public var tap: Tap?
    public var status: SensorStatus?
    public var message: String?
    public var detectorRevision: Int?

    public init(kind: Kind, tap: Tap? = nil, status: SensorStatus? = nil, message: String? = nil,
                detectorRevision: Int? = nil) {
        self.kind = kind
        self.tap = tap
        self.status = status
        self.message = message
        self.detectorRevision = detectorRevision
    }
}

/// app → knockd
public struct ClientMessage: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case config }
    public var kind: Kind
    public var threshold: Double?
    /// Whether the app wants knocks now. The sensor sleeps while no app does.
    /// An app from before this was here always does.
    public var listening: Bool?

    public init(kind: Kind, threshold: Double? = nil, listening: Bool? = nil) {
        self.kind = kind
        self.threshold = threshold
        self.listening = listening
    }
}

public enum LineCodec {
    public static func encode<T: Encodable>(_ value: T) -> Data? {
        guard var data = try? JSONEncoder().encode(value) else { return nil }
        data.append(0x0A)
        return data
    }

    public static func decode<T: Decodable>(_ type: T.Type, from line: Data) -> T? {
        try? JSONDecoder().decode(type, from: line)
    }
}

/// Splits a byte stream into lines.
public struct LineBuffer: Sendable {
    private var data = Data()

    public init() {}

    public mutating func append(_ chunk: Data) -> [Data] {
        data.append(chunk)
        var lines: [Data] = []
        while let i = data.firstIndex(of: 0x0A) {
            lines.append(Data(data[data.startIndex..<i]))
            data = Data(data[(i + 1)...])
        }
        if data.count > 1 << 20 { data.removeAll() }
        return lines
    }
}
