import Foundation

public enum CalibrationMethod: String, Codable, Hashable, Sendable {
    /// Speaker → built-in mic loopback: the only supported method.
    case loopback
    /// The app can't hear its own click on this route (headphones, Bluetooth);
    /// sessions are refused.
    case unsupported
}

public enum CalibrationConfidence: String, Codable, Hashable, Sendable { case high, medium, low }

/// A stored round-trip latency for one route.
public struct CalibrationRecord: Codable, Hashable, Sendable {
    public var key: RouteKey
    /// Round-trip residual R in seconds (onset on input timeline − scheduled click time).
    public var residualSeconds: Double
    public var method: CalibrationMethod
    public var confidence: CalibrationConfidence
    public var spreadMs: Double
    public var clicksUsed: Int
    public var reportedOutputLatency: Double
    public var reportedInputLatency: Double
    public var ioBufferDuration: Double
    public var deviceModel: String
    public var osVersion: String
    public var date: Date
    /// Click bleed after cancellation + notches (speaker loopback only).
    public var bleed: ClickBleedModel?
    /// The click as heard by the mic (speaker loopback only).
    public var template: ClickTemplate?

    public init(key: RouteKey, residualSeconds: Double, method: CalibrationMethod, confidence: CalibrationConfidence,
                spreadMs: Double, clicksUsed: Int, route: AudioRouteInfo, deviceModel: String, osVersion: String,
                date: Date, bleed: ClickBleedModel? = nil, template: ClickTemplate? = nil) {
        self.key = key
        self.residualSeconds = residualSeconds
        self.method = method
        self.confidence = confidence
        self.spreadMs = spreadMs
        self.clicksUsed = clicksUsed
        reportedOutputLatency = route.reportedOutputLatency
        reportedInputLatency = route.reportedInputLatency
        ioBufferDuration = route.ioBufferDuration
        self.deviceModel = deviceModel
        self.osVersion = osVersion
        self.date = date
        self.bleed = bleed
        self.template = template
    }
}

public enum CalibrationValidity: Hashable, Sendable {
    case valid
    case invalid(Reason)
    public enum Reason: String, Hashable, Sendable {
        case differentRoute, reportedLatencyChanged, bufferChanged, osChanged, tooOld, bluetoothReconnected
    }
    public var isValid: Bool { self == .valid }
}

public struct CalibrationPolicy: Hashable, Sendable {
    public var maxReportedLatencyChangeSeconds = 0.002
    public var maxAgeSeconds: Double = 30 * 24 * 3600
    public init() {}

    /// Whether a stored record can be used for the current route.
    /// `bluetoothConnectedSince` is when the current BT connection started.
    public func validity(of r: CalibrationRecord, for route: AudioRouteInfo, osVersion: String, now: Date,
                         bluetoothConnectedSince: Date? = nil) -> CalibrationValidity {
        if r.key != route.key { return .invalid(.differentRoute) }
        if abs(r.reportedOutputLatency - route.reportedOutputLatency) > maxReportedLatencyChangeSeconds
            || abs(r.reportedInputLatency - route.reportedInputLatency) > maxReportedLatencyChangeSeconds {
            return .invalid(.reportedLatencyChanged)
        }
        if abs(r.ioBufferDuration - route.ioBufferDuration) > 0.0005 { return .invalid(.bufferChanged) }
        if r.osVersion != osVersion { return .invalid(.osChanged) }
        if now.timeIntervalSince(r.date) > maxAgeSeconds { return .invalid(.tooOld) }
        if route.isBluetoothOutput, let since = bluetoothConnectedSince, since > r.date { return .invalid(.bluetoothReconnected) }
        return .valid
    }
}

public protocol CalibrationStore: AnyObject {
    func load(_ key: RouteKey) -> CalibrationRecord?
    func save(_ record: CalibrationRecord) throws
    /// Device constant δ = R_loopback(speaker) − (reportedOut + reportedIn).
    var deviceDelta: Double? { get set }
}

/// Keeps all records in one JSON file (small: one entry per route).
public final class JSONCalibrationStore: CalibrationStore {
    private struct FileContents: Codable {
        /// Raise when the click sound changes: templates of the old one are useless.
        static let current = 2
        var version = FileContents.current
        var records: [String: CalibrationRecord] = [:]
        var deviceDelta: Double?
    }

    public let fileURL: URL
    private var contents: FileContents

    public init(fileURL: URL) {
        self.fileURL = fileURL
        if let data = try? Data(contentsOf: fileURL), let c = try? Self.decoder.decode(FileContents.self, from: data),
           c.version == FileContents.current {
            contents = c
        } else {
            contents = FileContents()
        }
    }

    public func load(_ key: RouteKey) -> CalibrationRecord? { contents.records[key.description] }

    public func save(_ record: CalibrationRecord) throws {
        contents.records[record.key.description] = record
        try persist()
    }

    public var deviceDelta: Double? {
        get { contents.deviceDelta }
        set { contents.deviceDelta = newValue; try? persist() }
    }

    private func persist() throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(contents).write(to: fileURL, options: .atomic)
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .prettyPrinted]
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
