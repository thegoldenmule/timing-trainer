/// How the mic heard one of the app's own clicks, compared with calibration.
public struct ClickCheck: Codable, Hashable, Sendable {
    public enum Result: UInt8, Codable, Sendable {
        case heard = 0
        /// The click should have been audible but wasn't there.
        case missing = 1
        /// Another sound (usually a hit on the beat) covered it, so nothing can be said.
        case masked = 2
    }
    public var beat: Int
    public var result: Result
    /// Arrival time minus the calibrated arrival time; nil unless heard.
    public var offsetMs: Float?
    /// Loudness relative to calibration; nil unless heard.
    public var gainDb: Float?
    /// Similarity to the calibrated click, 0...1.
    public var correlation: Float
    /// The hit detector's noise floor at the time (dBFS), for diagnosis.
    public var noiseFloorDb: Float?

    public init(beat: Int, result: Result, offsetMs: Float? = nil, gainDb: Float? = nil,
                correlation: Float = 0, noiseFloorDb: Float? = nil) {
        self.beat = beat
        self.result = result
        self.offsetMs = offsetMs
        self.gainDb = gainDb
        self.correlation = correlation
        self.noiseFloorDb = noiseFloorDb
    }
}

/// What recent click checks say about the calibration.
public enum ClickStatus: Hashable, Sendable {
    /// No usable click yet.
    case waiting
    case good(offsetMs: Double)
    /// Clicks arrive at a different time than when calibrated.
    case shifted(offsetMs: Double)
    /// The volume (or phone position) changed since calibration.
    case louder, quieter
    case notHeard

    public static let maxOffsetMs = 2.0
    public static let maxGainDb = 3.0

    /// `recent` is oldest first. Masked clicks are ignored; medians of the last
    /// few heard clicks keep one odd reading from changing the status.
    public static func from(_ recent: [ClickCheck]) -> ClickStatus {
        let usable = recent.filter { $0.result != .masked }
        guard !usable.isEmpty else { return .waiting }
        if usable.count >= 3, usable.suffix(3).allSatisfy({ $0.result == .missing }) { return .notHeard }
        let heard = usable.filter { $0.result == .heard }.suffix(5)
        guard !heard.isEmpty else { return .waiting }
        let offset = OffsetStats.median(heard.map { Double($0.offsetMs ?? 0) })
        let gain = OffsetStats.median(heard.map { Double($0.gainDb ?? 0) })
        if abs(offset) > maxOffsetMs { return .shifted(offsetMs: offset) }
        if gain > maxGainDb { return .louder }
        if gain < -maxGainDb { return .quieter }
        return .good(offsetMs: offset)
    }
}
