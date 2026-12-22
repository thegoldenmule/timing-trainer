/// A click the metronome plays. `beat` is relative to beat 0 (negative in the count-in).
public struct ClickEvent: Hashable, Sendable {
    public let beat: Int
    public let sampleTime: Int64
    public let accent: Bool
    /// nil during the count-in.
    public let stageIndex: Int?
    public init(beat: Int, sampleTime: Int64, accent: Bool, stageIndex: Int?) {
        self.beat = beat
        self.sampleTime = sampleTime
        self.accent = accent
        self.stageIndex = stageIndex
    }
}

/// A detected drum hit in session samples, already latency-corrected.
public struct DetectedHit: Hashable, Sendable {
    public let time: Double
    public let strength: Float?
    /// How far the attack rose above the sound just before it (dB), if measured.
    public let riseDb: Float?
    /// Loudness at the attack (dBFS), if measured.
    public let levelDb: Float?
    public init(time: Double, strength: Float? = nil, levelDb: Float? = nil, riseDb: Float? = nil) {
        self.time = time
        self.strength = strength
        self.levelDb = levelDb
        self.riseDb = riseDb
    }
}

/// How close a hit was, by |offset|. Drives colors; direction is shown by position.
public enum AccuracyBand: Int, Codable, Hashable, Sendable, CaseIterable {
    case onBeat, slightlyOff, off, wayOff

    public init(offsetMs: Double, thresholds: AccuracyThresholds = .default) {
        let a = abs(offsetMs)
        if a <= thresholds.onBeatMs { self = .onBeat }
        else if a <= thresholds.slightlyOffMs { self = .slightlyOff }
        else if a <= thresholds.offMs { self = .off }
        else { self = .wayOff }
    }
}

public struct AccuracyThresholds: Codable, Hashable, Sendable {
    public var onBeatMs: Double
    public var slightlyOffMs: Double
    public var offMs: Double
    public init(onBeatMs: Double = 10, slightlyOffMs: Double = 25, offMs: Double = 50) {
        self.onBeatMs = onBeatMs
        self.slightlyOffMs = slightlyOffMs
        self.offMs = offMs
    }
    public static let `default` = AccuracyThresholds()
}
