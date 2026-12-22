import Foundation

/// Tunable costs for `AlignmentMatcher` and `LiveTracker`. Offsets in the
/// emission term are measured as a fraction of the local gap between notes
/// (the previous gap for early hits, the next gap for late ones).
public struct AlignmentParameters: Codable, Hashable, Sendable {
    /// Emission spread and hard gate where the click supports the pulse
    /// (Standard, quarters, halves). The gate is past half a gap so a dense
    /// pattern played uniformly late can still match; smoothness keeps strays out.
    public var supportedSigma: Double = 0.35
    public var supportedGate: Double = 0.75
    /// Emission spread and hard gate in sparse stages (wholes, every two bars,
    /// silence), where the drummer may drift past half a gap.
    public var sparseSigma: Double = 0.6
    public var sparseGate: Double = 1.5
    /// Candidate notes either side of the nearest note in supported stages.
    public var supportedRadiusNotes: Int = 2
    /// Candidate span either side of the nearest note in sparse stages, in beats.
    public var sparseRadiusBeats: Double = 1.5
    /// Spread of the change in offset between consecutive matched notes (ms per note step,
    /// scaled by √steps when notes were skipped).
    public var smoothnessSigmaMs: Double = 25
    public var missPenalty: Double = 6
    public var extraPenalty: Double = 6
    /// Beam width: alignment states kept after each hit.
    public var maxStates: Int = 64

    public init() {}
    public static let `default` = AlignmentParameters()

    func isSparse(_ kind: StageKind) -> Bool {
        switch kind {
        case .wholes, .everyTwoBars, .silence: return true
        case .continuous, .quarters, .halves: return false
        }
    }
}

/// Monotonic, drift-tracking alignment of hits to expected notes (Viterbi-style
/// over "last matched ordinal" states with a beam). Unlike `NearestMatcher` it
/// follows a drummer who drifts more than half a beat through silent stages,
/// keeps a truly skipped note as one miss, and resolves dense patterns played
/// uniformly late by preferring a smooth offset path.
public struct AlignmentMatcher: Matcher {
    public var parameters: AlignmentParameters
    /// Don't count notes before the first matched one as misses.
    public var trimLeadingMisses: Bool

    public init(parameters: AlignmentParameters = .default, trimLeadingMisses: Bool = true) {
        self.parameters = parameters
        self.trimLeadingMisses = trimLeadingMisses
    }

    public func match(hits rawHits: [DetectedHit], timeline: ExpectedTimeline, scoredRange: Range<Int>) -> MatchResult {
        let p = parameters
        let grid = timeline.grid
        let hits = MatchPreprocessing.prepare(rawHits, sampleRate: grid.sampleRate)
        var outcomes = [HitOutcome](repeating: .ignored, count: hits.count)
        guard !scoredRange.isEmpty else {
            return MatchResult(hits: hits, hitOutcomes: outcomes, offsetsByOrdinal: [:], missedOrdinals: [], scoredRange: scoredRange)
        }
        let first = scoredRange.lowerBound
        let last = scoredRange.upperBound - 1
        let geometry = NoteGeometry(timeline: timeline, parameters: p)
        let windowStart = timeline.time(ofOrdinal: first) - 0.5 * timeline.gap(around: first).prev
        let normalEnd = timeline.time(ofOrdinal: last) + 0.5 * timeline.gap(around: last).next
        let extendedEnd = timeline.time(ofOrdinal: last) + geometry.gate(last) * timeline.gap(around: last).next

        var search = AlignmentSearch(geometry: geometry, range: scoredRange, trimLeadingMisses: trimLeadingMisses,
                                     recordsTrace: true)
        for (i, h) in hits.enumerated() where h.time >= windowStart && h.time <= extendedEnd {
            search.ingest(hitTime: h.time, index: i)
        }

        var offsets: [Int: Double] = [:]
        var t = search.best(lastOrdinal: last).trace
        while t >= 0 {
            let s = search.arena[t]
            if let n = s.ordinal {
                offsets[n] = s.offsetMs
                outcomes[s.hit] = .matched(ordinal: n, offsetMs: s.offsetMs)
            } else {
                // Strays outside the normal scored window are ignored, not extras.
                let ht = hits[s.hit].time
                outcomes[s.hit] = ht > normalEnd ? .ignored : .extra
            }
            t = s.parent
        }
        let missFrom = (trimLeadingMisses ? offsets.keys.min() : nil) ?? first
        let missed = scoredRange.filter { $0 >= missFrom && offsets[$0] == nil }
        return MatchResult(hits: hits, hitOutcomes: outcomes, offsetsByOrdinal: offsets,
                           missedOrdinals: missed, scoredRange: scoredRange)
    }
}

/// The forward pass of the alignment, one hit at a time. `AlignmentMatcher`
/// runs it over a whole session and walks the trace back; `LiveTracker` keeps
/// one running and reads the best path so far.
struct AlignmentSearch: Sendable {
    struct Node: Sendable {
        var cost: Double
        var lastOffsetMs: Double?
        /// Matched hits on this path, and the sum of their offsets.
        var count = 0
        var sumMs = 0.0
        /// The newest hit was matched (to this state's ordinal), not left as an extra.
        var matchedNewest = false
        var trace = -1   // index into the arena, -1 = none
    }

    struct Step: Sendable {
        let hit: Int
        let ordinal: Int?   // nil = extra
        let offsetMs: Double
        let parent: Int
    }

    let geometry: NoteGeometry
    let range: Range<Int>
    let trimLeadingMisses: Bool
    /// Off for live use, where only the running totals are needed.
    let recordsTrace: Bool
    /// Best path per "last matched ordinal"; `range.lowerBound - 1` = nothing matched yet.
    private(set) var states: [Int: Node]
    private(set) var arena: [Step] = []

    init(geometry: NoteGeometry, range: Range<Int>, trimLeadingMisses: Bool, recordsTrace: Bool) {
        self.geometry = geometry
        self.range = range
        self.trimLeadingMisses = trimLeadingMisses
        self.recordsTrace = recordsTrace
        states = [range.lowerBound - 1: Node(cost: 0)]
    }

    mutating func ingest(hitTime: Double, index: Int = 0) {
        let p = geometry.parameters
        let first = range.lowerBound
        let start = first - 1
        let cands = geometry.candidates(for: hitTime, in: range)
        var next: [Int: Node] = [:]
        func relax(_ j: Int, _ node: Node, ordinal: Int?, offsetMs: Double) {
            if let cur = next[j], cur.cost <= node.cost { return }
            var node = node
            if recordsTrace {
                arena.append(Step(hit: index, ordinal: ordinal, offsetMs: offsetMs, parent: node.trace))
                node.trace = arena.count - 1
            }
            next[j] = node
        }
        for (j, node) in states {
            var extra = node
            extra.cost += p.extraPenalty
            extra.matchedNewest = false
            relax(j, extra, ordinal: nil, offsetMs: 0)
            for c in cands where c > j {
                guard let e = geometry.emission(hitTime: hitTime, ordinal: c) else { continue }
                let skipped = j == start ? (trimLeadingMisses ? 0 : c - first) : c - j - 1
                var matched = node
                matched.cost += e.cost + Double(skipped) * p.missPenalty
                if let lastMs = node.lastOffsetMs {
                    let z = (e.offsetMs - lastMs) / (p.smoothnessSigmaMs * Double(c - j).squareRoot())
                    matched.cost += z * z
                }
                matched.lastOffsetMs = e.offsetMs
                matched.count += 1
                matched.sumMs += e.offsetMs
                matched.matchedNewest = true
                relax(c, matched, ordinal: c, offsetMs: e.offsetMs)
            }
        }
        if next.count > p.maxStates {
            let kept = next.sorted { $0.value.cost < $1.value.cost }.prefix(p.maxStates)
            next = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
        states = next
    }

    /// The cheapest path, counting notes after its last match up to `lastOrdinal` as misses.
    func best(lastOrdinal: Int) -> (ordinal: Int, node: Node, trace: Int) {
        func total(_ e: (key: Int, value: Node)) -> Double {
            e.value.cost + Double(max(0, lastOrdinal - e.key)) * geometry.parameters.missPenalty
        }
        let b = states.min { a, b in
            let ta = total(a), tb = total(b)
            return ta < tb || (ta == tb && a.key < b.key)
        }!
        return (b.key, b.value, b.value.trace)
    }
}

/// Per-note gates, spreads and candidate windows shared by the batch and live matchers.
struct NoteGeometry: Sendable {
    let timeline: ExpectedTimeline
    let parameters: AlignmentParameters

    var notesPerBeat: Double { Double(timeline.notesPerCycle) / Double(timeline.pattern.cycleBeats) }

    func isSparse(_ n: Int) -> Bool {
        let map = timeline.stageMap
        let bar = Int((timeline.beat(ofOrdinal: n) / Double(timeline.grid.timeSignature.beatsPerBar)).rounded(.down))
        return parameters.isSparse(map.stages[map.stageIndex(forBar: bar)].kind)
    }

    func gate(_ n: Int) -> Double { isSparse(n) ? parameters.sparseGate : parameters.supportedGate }

    /// Ordinals worth trying for a hit at `time`, clamped to `range`.
    func candidates(for time: Double, in range: Range<Int>, around center: Int? = nil) -> ClosedRange<Int> {
        let n0 = center ?? timeline.nearestOrdinal(to: time)
        let radius = isSparse(n0)
            ? max(parameters.supportedRadiusNotes, Int((parameters.sparseRadiusBeats * notesPerBeat).rounded(.up)))
            : parameters.supportedRadiusNotes
        let lo = max(range.lowerBound, n0 - radius)
        let hi = min(range.upperBound - 1, n0 + radius)
        return lo <= hi ? lo...hi : range.lowerBound...range.lowerBound
    }

    /// Emission cost and offset for matching a hit to note `n`, or nil if gated out.
    func emission(hitTime: Double, ordinal n: Int) -> (cost: Double, offsetMs: Double)? {
        let off = hitTime - timeline.time(ofOrdinal: n)
        let g = timeline.gap(around: n)
        let frac = off / (off < 0 ? g.prev : g.next)
        let sparse = isSparse(n)
        let gate = sparse ? parameters.sparseGate : parameters.supportedGate
        guard abs(frac) <= gate + 1e-9 else { return nil }
        let z = frac / (sparse ? parameters.sparseSigma : parameters.supportedSigma)
        return (z * z, timeline.grid.ms(samples: off))
    }
}
