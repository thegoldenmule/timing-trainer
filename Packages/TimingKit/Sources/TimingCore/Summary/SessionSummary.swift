import Foundation

public struct HitCounts: Codable, Hashable, Sendable {
    /// matched + missed (leading misses trimmed).
    public var expected: Int
    public var matched: Int
    public var missed: Int
    public var extra: Int
    public init(expected: Int, matched: Int, missed: Int, extra: Int) {
        self.expected = expected
        self.matched = matched
        self.missed = missed
        self.extra = extra
    }
}

public struct StageSummary: Codable, Hashable, Sendable {
    public var index: Int
    public var kind: StageKind
    /// Scored bars covered by this stage (as far as the session got).
    public var bars: ClosedRange<Int>
    public var stats: OffsetStats?
    public var counts: HitCounts
    /// OLS slope of offset against bar, ms per bar.
    public var driftMsPerBar: Double?
    public var lostPulse: Bool
    /// The session got into this stage.
    public var reached: Bool
}

public struct PositionSummary: Codable, Hashable, Sendable {
    public var patternIndex: Int
    public var label: String
    public var stats: OffsetStats?
    public var missed: Int
}

/// One event for the session chart.
public struct HitRecord: Codable, Hashable, Sendable {
    public enum Kind: UInt8, Codable, Sendable { case matched = 0, missed = 1, extra = 2 }
    /// Seconds since beat 0 (hit time for matched/extra, expected time for missed).
    public var t: Float
    /// nil for missed and extra.
    public var offsetMs: Float?
    public var kind: Kind
    public var stage: UInt8
    /// Pattern position index.
    public var pos: UInt8
    public var onClick: Bool
    /// Loudness (dBFS) and attack rise (dB) from the detector, for telling hits
    /// from noise and click bleed. nil for misses and in older sessions.
    public var levelDb: Float? = nil
    public var riseDb: Float? = nil
}

public struct SessionSummary: Codable, Identifiable, Hashable, Sendable {
    public var schemaVersion: Int = 1
    /// 2: taps far from the others are scored instead of dropped.
    public var scoringVersion: Int = 2
    public var id: UUID
    public var date: Date
    public var mode: SessionMode
    public var bpm: Double
    public var timeSignature: TimeSignature
    public var patternID: String
    public var durationSeconds: Double
    public var latencyMs: Double
    public var audioRoute: String?
    /// Over all matched hits. nil when nothing matched.
    public var overall: OffsetStats?
    public var counts: HitCounts
    public var verdict: Verdict
    public var consistencyScore: Int
    /// Confetti-worthy.
    public var isTight: Bool
    public var stages: [StageSummary]
    public var positions: [PositionSummary]
    public var hits: [HitRecord]
    /// How the mic heard each of the app's clicks. nil in older sessions.
    public var clickChecks: [ClickCheck]? = nil

    /// Dropout: first reached stage whose |mean| exceeds the verdict threshold or that lost the pulse.
    public func driftStartStageIndex(thresholds: ScoringThresholds = .default) -> Int? {
        let beatMs = 60_000 / bpm
        let t = max(thresholds.verdictMinMs, thresholds.verdictBeatFraction * beatMs)
        return stages.first { $0.reached && ($0.lostPulse || abs($0.stats?.meanMs ?? 0) > t) }?.index
    }
}

/// Session facts the timing model doesn't know.
public struct SessionMeta: Hashable, Sendable {
    public var id: UUID
    public var date: Date
    public var durationSeconds: Double
    public var latencyMs: Double
    public var audioRoute: String?
    public init(id: UUID = UUID(), date: Date = Date(), durationSeconds: Double, latencyMs: Double = 0, audioRoute: String? = nil) {
        self.id = id
        self.date = date
        self.durationSeconds = durationSeconds
        self.latencyMs = latencyMs
        self.audioRoute = audioRoute
    }
}
