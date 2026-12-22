import Foundation

/// One hit scored live.
public struct LiveMatch: Hashable, Sendable {
    public let ordinal: Int
    public let offsetMs: Double
    public let note: ExpectedNote
}

/// Incremental matcher for the live screen. It runs the same alignment as
/// `AlignmentMatcher` one hit at a time and reports the best path so far, so
/// the running mean agrees with the summary. A sound between beats that first
/// looked like a hit stops counting once the real hit arrives. (Committing to
/// each hit as it came let strays take the next beat and push the live mean
/// over 100 ms away from the summary.)
public struct LiveTracker: Sendable {
    public let timeline: ExpectedTimeline
    private var search: AlignmentSearch
    private let windowStart: Double
    private var lastHitTime = -Double.infinity

    /// Hits matched on the best path so far.
    public private(set) var count = 0
    /// Mean offset of those hits.
    public private(set) var meanMs: Double?
    /// Mean offset over the last eight notes, so the live number follows the player.
    public private(set) var recentMeanMs: Double?

    public init(timeline: ExpectedTimeline, parameters: AlignmentParameters = .default) {
        self.timeline = timeline
        search = AlignmentSearch(geometry: NoteGeometry(timeline: timeline, parameters: parameters),
                                 range: 0..<max(1, timeline.endOrdinal ?? Int.max),
                                 trimLeadingMisses: true, recordsTrace: false)
        windowStart = timeline.time(ofOrdinal: 0) - 0.5 * timeline.gap(around: 0).prev
    }

    /// Returns the match, or nil for count-in hits, hits past the mode's end,
    /// and extras (double triggers, strays). `meanMs` and `count` can change
    /// even when this returns nil. Hits must arrive in time order.
    public mutating func ingest(_ hit: DetectedHit) -> LiveMatch? {
        // Same clean-up as `MatchPreprocessing`: drop non-finite times and near-duplicates.
        guard hit.time.isFinite, hit.time >= windowStart,
              hit.time - lastHitTime >= timeline.grid.samples(ms: 1) else { return nil }
        lastHitTime = hit.time
        search.ingest(hitTime: hit.time)

        // Only notes whose window has closed can count as missed yet.
        let best = search.best(lastOrdinal: timeline.scoredRange(stopTime: hit.time).upperBound - 1)
        count = best.node.count
        meanMs = count > 0 ? best.node.sumMs / Double(count) : nil
        let recent = best.node.recent
        recentMeanMs = recent.isEmpty ? nil : recent.reduce(0) { $0 + $1.ms } / Double(recent.count)
        guard best.node.matchedNewest, let offset = best.node.lastOffsetMs else { return nil }
        return LiveMatch(ordinal: best.ordinal, offsetMs: offset, note: timeline.note(ordinal: best.ordinal))
    }
}
