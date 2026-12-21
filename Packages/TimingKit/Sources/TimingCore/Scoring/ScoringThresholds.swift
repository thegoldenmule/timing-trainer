/// Tunable scoring constants. Starting guesses; tune on real drummers.
public struct ScoringThresholds: Codable, Hashable, Sendable {
    /// Verdict threshold T = max(verdictMinMs, verdictBeatFraction × beat).
    public var verdictMinMs: Double = 8
    public var verdictBeatFraction: Double = 0.015
    public var minMatchedForVerdict: Int = 8

    /// Consistency score = clamp(100 − (sd − perfectSdMs) × pointsPerMs, 0, 100).
    public var consistencyPerfectSdMs: Double = 5
    public var consistencyPointsPerMs: Double = 2.5

    // isTight (confetti)
    public var tightMinMatched: Int = 32
    public var tightMinDurationSeconds: Double = 30
    public var tightMaxAbsMeanMs: Double = 5
    public var tightMaxSdMs: Double = 12
    public var tightMaxMissRate: Double = 0.05
    public var tightMaxExtraRate: Double = 0.05
    public var tightDropoutStageMaxAbsMeanMs: Double = 15

    /// A stage "lost the pulse" when a matched offset reaches this fraction of the local gap,
    /// or more than `lostPulseMissRate` of its notes were missed.
    public var lostPulseGapFraction: Double = 0.45
    public var lostPulseMissRate: Double = 0.5

    public init() {}
    public static let `default` = ScoringThresholds()
}

public enum Verdict: String, Codable, Hashable, Sendable {
    case rushing, dragging, lockedIn, notEnoughData

    /// One caps word for the summary card.
    public var title: String {
        switch self {
        case .rushing: return "RUSHING"
        case .dragging: return "DRAGGING"
        case .lockedIn: return "LOCKED IN"
        case .notEnoughData: return "NOT ENOUGH HITS"
        }
    }

    /// Rushing/dragging need |mean| > T and the mean to be significant (|mean| > 2·sd/√n).
    public static func from(stats: OffsetStats?, beatMs: Double, thresholds: ScoringThresholds = .default) -> Verdict {
        guard let s = stats, s.count >= thresholds.minMatchedForVerdict else { return .notEnoughData }
        let t = max(thresholds.verdictMinMs, thresholds.verdictBeatFraction * beatMs)
        let significant = abs(s.meanMs) > 2 * s.sdMs / Double(s.count).squareRoot()
        if s.meanMs < -t && significant { return .rushing }
        if s.meanMs > t && significant { return .dragging }
        return .lockedIn
    }
}
