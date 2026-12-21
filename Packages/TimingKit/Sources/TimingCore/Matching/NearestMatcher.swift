import Foundation

/// Greedy matcher: each hit goes to the nearest expected note (windows are
/// ±half the gap to each neighbour); one hit per note, the closer one wins.
/// Fails when the drummer drifts past half a gap (e.g. in long silences):
/// offsets flip sign. `AlignmentMatcher` handles that.
public struct NearestMatcher: Matcher {
    /// Don't count notes before the first matched one as misses (coming in late isn't a timing error).
    public var trimLeadingMisses: Bool

    public init(trimLeadingMisses: Bool = true) { self.trimLeadingMisses = trimLeadingMisses }

    public func match(hits rawHits: [DetectedHit], timeline: ExpectedTimeline, scoredRange: Range<Int>) -> MatchResult {
        let grid = timeline.grid
        let hits = MatchPreprocessing.prepare(rawHits, sampleRate: grid.sampleRate)
        var outcomes = [HitOutcome](repeating: .ignored, count: hits.count)
        guard !scoredRange.isEmpty else {
            return MatchResult(hits: hits, hitOutcomes: outcomes, offsetsByOrdinal: [:], missedOrdinals: [], scoredRange: scoredRange)
        }
        let first = scoredRange.lowerBound
        let last = scoredRange.upperBound - 1
        let windowStart = timeline.time(ofOrdinal: first) - 0.5 * timeline.gap(around: first).prev
        let windowEnd = timeline.time(ofOrdinal: last) + 0.5 * timeline.gap(around: last).next

        // ordinal -> (hit index, |offset| samples)
        var claims: [Int: (Int, Double)] = [:]
        for (i, h) in hits.enumerated() {
            guard h.time >= windowStart, h.time <= windowEnd else { continue }
            let n = min(max(timeline.nearestOrdinal(to: h.time), first), last)
            let d = abs(h.time - timeline.time(ofOrdinal: n))
            if let (j, dj) = claims[n] {
                if d < dj {
                    outcomes[j] = .extra
                    claims[n] = (i, d)
                } else {
                    outcomes[i] = .extra
                    continue
                }
            } else {
                claims[n] = (i, d)
            }
        }
        var offsets: [Int: Double] = [:]
        for (n, (i, _)) in claims {
            let ms = grid.ms(samples: hits[i].time - timeline.time(ofOrdinal: n))
            offsets[n] = ms
            outcomes[i] = .matched(ordinal: n, offsetMs: ms)
        }
        let missFrom = (trimLeadingMisses ? offsets.keys.min() : nil) ?? first
        let missed = scoredRange.filter { $0 >= missFrom && offsets[$0] == nil }
        return MatchResult(hits: hits, hitOutcomes: outcomes, offsetsByOrdinal: offsets,
                           missedOrdinals: missed, scoredRange: scoredRange)
    }
}
