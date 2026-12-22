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
    /// Arrival error left after lining up to the click; nil unless heard.
    public var offsetMs: Float?
    /// Loudness relative to calibration; nil unless heard.
    public var gainDb: Float?
    /// Similarity to the calibrated click, 0...1.
    public var correlation: Float
    /// The hit detector's noise floor at the time (dBFS), for diagnosis.
    public var noiseFloorDb: Float?
    /// How far the click's arrival had moved from calibration (already corrected for).
    public var correctionMs: Float?
    /// The click sounded different (phone moved, volume changed), so the app lined up to it again.
    public var relearned: Bool?

    public init(beat: Int, result: Result, offsetMs: Float? = nil, gainDb: Float? = nil,
                correlation: Float = 0, noiseFloorDb: Float? = nil, correctionMs: Float? = nil) {
        self.beat = beat
        self.result = result
        self.offsetMs = offsetMs
        self.gainDb = gainDb
        self.correlation = correlation
        self.noiseFloorDb = noiseFloorDb
        self.correctionMs = correctionMs
    }
}

/// Whether the app currently hears its own click and has lined up to it.
public enum ClickStatus: Hashable, Sendable {
    /// Still finding the click.
    case waiting
    /// The click is heard and set to 0 ms; hits are measured from it.
    case synced
    case notHeard

    /// `recent` is oldest first. Masked clicks are ignored.
    public static func from(_ recent: [ClickCheck]) -> ClickStatus {
        let usable = recent.filter { $0.result != .masked }
        if usable.count >= 3, usable.suffix(3).allSatisfy({ $0.result == .missing }) { return .notHeard }
        return usable.contains { $0.result == .heard } ? .synced : .waiting
    }
}
