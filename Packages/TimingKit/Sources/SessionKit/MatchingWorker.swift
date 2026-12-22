import Foundation
import TimingCore

/// Matches hits one at a time for the live screen. The default is TimingCore's
/// `LiveTracker`, which follows drift through silent stretches.
public protocol LiveMatching: Sendable {
    /// Returns the ordinal and offset for a hit, or nil if it's an extra,
    /// in the count-in, or past the mode's end.
    mutating func match(_ hit: DetectedHit, timeline: ExpectedTimeline) -> (ordinal: Int, offsetMs: Double)?
    /// Mean offset and number of matched hits so far. Earlier matches may be
    /// revised, so this isn't always the mean of what `match` returned.
    var meanMs: Double? { get }
    /// Mean offset over the last few notes, for the live number.
    var recentMeanMs: Double? { get }
    var count: Int { get }
}

extension LiveTracker: LiveMatching {
    public mutating func match(_ hit: DetectedHit, timeline: ExpectedTimeline) -> (ordinal: Int, offsetMs: Double)? {
        guard let m = ingest(hit) else { return nil }
        return (m.ordinal, m.offsetMs)
    }
}

/// Nearest expected note, one hit per note (a second hit on a taken note is an extra).
public struct NearestLiveMatcher: LiveMatching {
    private var taken = Set<Int>()
    private var sumMs = 0.0
    private var recent: [Double] = []
    public init() {}

    public var count: Int { taken.count }
    public var meanMs: Double? { taken.isEmpty ? nil : sumMs / Double(taken.count) }

    public var recentMeanMs: Double? { recent.isEmpty ? nil : recent.reduce(0, +) / Double(recent.count) }

    public mutating func match(_ hit: DetectedHit, timeline: ExpectedTimeline) -> (ordinal: Int, offsetMs: Double)? {
        let n = timeline.nearestOrdinal(to: hit.time)
        guard n >= 0 else { return nil }
        if let end = timeline.endOrdinal, n >= end { return nil }
        guard !taken.contains(n) else { return nil }
        taken.insert(n)
        let ms = timeline.grid.ms(samples: hit.time - timeline.time(ofOrdinal: n))
        sumMs += ms
        recent = (recent + [ms]).suffix(8)
        return (n, ms)
    }
}

/// Sits between hit detection and the UI. Takes latency-corrected hits in
/// session samples, scores them live into a `HitRingBuffer`, and at the end
/// runs the final matcher and scorer to build the `SessionSummary`.
/// Thread-safe; call from any non-real-time thread.
public final class MatchingWorker: @unchecked Sendable {
    public let timeline: ExpectedTimeline
    public let feed: HitRingBuffer
    public let finalMatcher: any Matcher
    public let minMatchedHits: Int
    public static let minPlayedFraction = 0.25
    private let hostTime: @Sendable (Double) -> UInt64

    private let lock = NSLock()
    private var liveMatcher: any LiveMatching
    private var hits: [DetectedHit] = []
    private var finished = false

    public init(timeline: ExpectedTimeline, feed: HitRingBuffer = HitRingBuffer(),
                finalMatcher: any Matcher = AlignmentMatcher(), liveMatcher: (any LiveMatching)? = nil,
                minMatchedHits: Int = 8, hostTime: @escaping @Sendable (Double) -> UInt64) {
        self.timeline = timeline
        self.feed = feed
        self.finalMatcher = finalMatcher
        self.liveMatcher = liveMatcher ?? LiveTracker(timeline: timeline)
        self.minMatchedHits = minMatchedHits
        self.hostTime = hostTime
    }

    /// Records hits and pushes live results to the feed. Returns the live hits produced.
    @discardableResult
    public func ingest(_ newHits: [DetectedHit]) -> [LiveHit] {
        lock.withLock {
            guard !finished else { return [] }
            var out: [LiveHit] = []
            for hit in newHits where hit.time.isFinite {
                hits.append(hit)
                let match = liveMatcher.match(hit, timeline: timeline)
                // Even an extra can revise earlier matches.
                feed.setRunning(meanMs: liveMatcher.recentMeanMs, count: liveMatcher.count)
                guard let m = match else { continue }
                let beat = Int(timeline.beat(ofOrdinal: m.ordinal).rounded(.down))
                let live = LiveHit(hostTime: hostTime(hit.time), offsetMs: Float(m.offsetMs), beatIndex: beat,
                                   band: AccuracyBand(offsetMs: m.offsetMs))
                feed.push(live)
                out.append(live)
            }
            return out
        }
    }

    public var recordedHitCount: Int { lock.withLock { hits.count } }

    /// Scores everything recorded up to `stopSample` (session samples).
    /// Returns `.tooShort` below `minMatchedHits` steady hits, or if fewer than
    /// `minPlayedFraction` of the notes were played steadily (stray sounds, not playing). Further `ingest` calls are ignored.
    public func finish(stopSample: Double, id: UUID = UUID(), date: Date = Date(),
                       latencyMs: Double = 0, audioRoute: String? = nil, clickChecks: [ClickCheck]? = nil,
                       thresholds: ScoringThresholds = .default) -> SessionOutcome {
        let recorded: [DetectedHit] = lock.withLock {
            finished = true
            return hits
        }
        let range = timeline.scoredRange(stopTime: stopSample)
        guard !range.isEmpty else { return .tooShort }
        let result = finalMatcher.match(hits: recorded, timeline: timeline, scoredRange: range)
        // Judge "was anyone playing" on steady hits only: the scoring match accepts
        // far-off taps, so random room noise would pass it.
        let steady = AlignmentMatcher(parameters: .steadyOnly).match(hits: recorded, timeline: timeline, scoredRange: range)
        let played = steady.offsetsByOrdinal.count
        guard played >= minMatchedHits,
              Double(played) >= Self.minPlayedFraction * Double(played + steady.missedOrdinals.count) else { return .tooShort }
        let grid = timeline.grid
        let duration = max(0, (stopSample - Double(grid.originSample)) / grid.sampleRate)
        let meta = SessionMeta(id: id, date: date, durationSeconds: duration, latencyMs: latencyMs, audioRoute: audioRoute)
        var summary = Scorer.summarize(match: result, timeline: timeline, meta: meta, thresholds: thresholds)
        summary.clickChecks = clickChecks
        return .completed(summary)
    }
}
