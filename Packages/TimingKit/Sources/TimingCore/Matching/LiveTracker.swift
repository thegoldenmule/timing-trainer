import Foundation

/// One hit scored live.
public struct LiveMatch: Hashable, Sendable {
    public let ordinal: Int
    public let offsetMs: Double
    public let note: ExpectedNote
}

/// Incremental matcher for the live screen. Each hit is matched immediately to
/// the note nearest its *predicted* time (expected time + an EMA of recent
/// offsets), never to a note at or before the last one matched. This follows
/// drift through silent stages. The final summary is re-scored with
/// `AlignmentMatcher`, so it can differ slightly from the last live value.
public struct LiveTracker: Sendable {
    public let timeline: ExpectedTimeline
    public var parameters: AlignmentParameters
    /// EMA weight of the newest offset.
    public var alpha: Double

    public private(set) var lastOrdinal: Int?
    public private(set) var predictedOffsetMs: Double = 0
    public private(set) var count: Int = 0
    private var sumMs: Double = 0

    public init(timeline: ExpectedTimeline, parameters: AlignmentParameters = .default, alpha: Double = 0.3) {
        self.timeline = timeline
        self.parameters = parameters
        self.alpha = alpha
    }

    /// Mean offset of the hits matched so far.
    public var meanMs: Double? { count > 0 ? sumMs / Double(count) : nil }

    /// Returns the match, or nil for count-in hits, hits past the mode's end,
    /// and extras (double triggers, strays).
    public mutating func ingest(_ hit: DetectedHit) -> LiveMatch? {
        guard hit.time.isFinite else { return nil }
        let grid = timeline.grid
        let geometry = NoteGeometry(timeline: timeline, parameters: parameters)
        // Count-in: before the first note's window.
        guard hit.time >= timeline.time(ofOrdinal: 0) - 0.5 * timeline.gap(around: 0).prev else { return nil }

        let predicted = hit.time - grid.samples(ms: predictedOffsetMs)
        let center = timeline.nearestOrdinal(to: predicted)
        let range = 0..<(timeline.endOrdinal ?? max(1, center + 64))
        guard !range.isEmpty else { return nil }
        let cands = geometry.candidates(for: predicted, in: range)

        var best: (n: Int, d: Double)?
        for n in cands {
            let d = abs(predicted - timeline.time(ofOrdinal: n))
            if best == nil || d < best!.d { best = (n, d) }
        }
        guard let b = best else { return nil }
        // The nearest note to the prediction is already taken: double trigger or stray.
        if let last = lastOrdinal, b.n <= last { return nil }
        guard let e = geometry.emission(hitTime: hit.time, ordinal: b.n) else { return nil }
        // Also gate around the prediction, so a stray mid-gap hit isn't taken in supported stages.
        let g = timeline.gap(around: b.n)
        let predOff = predicted - timeline.time(ofOrdinal: b.n)
        guard abs(predOff) <= geometry.gate(b.n) * (predOff < 0 ? g.prev : g.next) + 1e-9 else { return nil }

        lastOrdinal = b.n
        predictedOffsetMs = count == 0 ? e.offsetMs : alpha * e.offsetMs + (1 - alpha) * predictedOffsetMs
        count += 1
        sumMs += e.offsetMs
        return LiveMatch(ordinal: b.n, offsetMs: e.offsetMs, note: timeline.note(ordinal: b.n))
    }
}
