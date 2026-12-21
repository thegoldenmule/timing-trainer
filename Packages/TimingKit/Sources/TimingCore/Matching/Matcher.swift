import Foundation

public enum HitOutcome: Hashable, Sendable {
    case matched(ordinal: Int, offsetMs: Double)
    case extra
    /// Outside the scored range (count-in, after stop).
    case ignored
}

public struct MatchResult: Sendable {
    /// Hits after preprocessing (sorted, non-finite dropped, near-duplicates merged).
    public var hits: [DetectedHit]
    /// One outcome per entry in `hits`.
    public var hitOutcomes: [HitOutcome]
    /// Offset (ms) per matched ordinal.
    public var offsetsByOrdinal: [Int: Double]
    /// Ordinals in the scored range that weren't played (leading misses trimmed when the matcher does so).
    public var missedOrdinals: [Int]
    public var scoredRange: Range<Int>

    public init(hits: [DetectedHit], hitOutcomes: [HitOutcome], offsetsByOrdinal: [Int: Double],
                missedOrdinals: [Int], scoredRange: Range<Int>) {
        self.hits = hits
        self.hitOutcomes = hitOutcomes
        self.offsetsByOrdinal = offsetsByOrdinal
        self.missedOrdinals = missedOrdinals
        self.scoredRange = scoredRange
    }

    public var matchedOrdinals: Set<Int> { Set(offsetsByOrdinal.keys) }
    public var extraCount: Int { hitOutcomes.filter { $0 == .extra }.count }
}

/// Pairs detected hits with expected notes. `NearestMatcher` is the greedy
/// baseline; `AlignmentMatcher` (drift-tracking) will implement the same protocol.
public protocol Matcher: Sendable {
    func match(hits: [DetectedHit], timeline: ExpectedTimeline, scoredRange: Range<Int>) -> MatchResult
}

public enum MatchPreprocessing {
    /// Sorts, drops non-finite times and merges hits closer than `mergeMs` (keeps the first).
    public static func prepare(_ hits: [DetectedHit], sampleRate: Double, mergeMs: Double = 1) -> [DetectedHit] {
        let sorted = hits.filter { $0.time.isFinite }.sorted { $0.time < $1.time }
        let minGap = mergeMs / 1000 * sampleRate
        var out: [DetectedHit] = []
        out.reserveCapacity(sorted.count)
        for h in sorted {
            if let last = out.last, h.time - last.time < minGap { continue }
            out.append(h)
        }
        return out
    }
}
