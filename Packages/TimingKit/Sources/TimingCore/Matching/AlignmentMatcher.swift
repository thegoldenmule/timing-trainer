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
    /// Flat cost of a tap that breaks away from the player's line (their recent
    /// offset). It is paid once, and the line stays where it was, so one bad tap
    /// is scored as a bad tap and the next good one costs nothing. With the
    /// emission cost it stays below `extraPenalty` all the way to the limit, so
    /// a late tap shows live before the next one arrives.
    public var breakawayCost: Double = 4
    /// How far a breakaway tap may be from the beat, or from the player's line,
    /// and still be a tap: this fraction of the gap to the next note, and never
    /// more than `breakawayMaxMs`. Past that it is a miss plus an extra.
    public var breakawayGapFraction: Double = 0.4
    public var breakawayMaxMs: Double = 250
    /// Beam width: alignment states kept after each hit.
    public var maxStates: Int = 64

    public init() {}
    public static let `default` = AlignmentParameters()
    /// No breakaway taps: only a smooth run of hits matches. Random room noise
    /// doesn't, so this tells playing from noise.
    public static let steadyOnly: AlignmentParameters = {
        var p = AlignmentParameters()
        p.breakawayCost = .infinity
        return p
    }()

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
/// uniformly late by preferring a smooth offset path. A single tap far off that
/// path is still scored as a tap (see `AlignmentParameters.breakawayCost`).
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
    /// A path is known by its last matched note and by the note that set the
    /// player's line. They differ after a breakaway tap, which leaves the line alone.
    struct Key: Hashable, Comparable, Sendable {
        var last: Int
        var line: Int?

        static func < (a: Key, b: Key) -> Bool {
            a.last != b.last ? a.last < b.last : (a.line ?? Int.min) < (b.line ?? Int.min)
        }
    }

    struct Node: Sendable {
        var cost: Double
        /// Offset of the newest matched hit.
        var lastOffsetMs: Double?
        /// The player's line: offset of the last matched hit that wasn't a breakaway.
        var lineMs: Double?
        /// Matched hits on this path, and the sum of their offsets.
        var count = 0
        var sumMs = 0.0
        /// The latest matches, for the live number.
        var recent: [(ordinal: Int, ms: Double)] = []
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

    /// How many notes back `Node.recent` goes.
    static let recentNotes = 8

    let geometry: NoteGeometry
    let range: Range<Int>
    let trimLeadingMisses: Bool
    /// Off for live use, where only the running totals are needed.
    let recordsTrace: Bool
    /// Best path per key, in key order; `last == range.lowerBound - 1` = nothing matched yet.
    private(set) var states: [(key: Key, node: Node)]
    private(set) var arena: [Step] = []

    init(geometry: NoteGeometry, range: Range<Int>, trimLeadingMisses: Bool, recordsTrace: Bool) {
        self.geometry = geometry
        self.range = range
        self.trimLeadingMisses = trimLeadingMisses
        self.recordsTrace = recordsTrace
        states = [(Key(last: range.lowerBound - 1, line: nil), Node(cost: 0))]
    }

    mutating func ingest(hitTime: Double, index: Int = 0) {
        let p = geometry.parameters
        let first = range.lowerBound
        let start = first - 1
        let cands = geometry.candidates(for: hitTime, in: range).compactMap { n in
            geometry.emission(hitTime: hitTime, ordinal: n).map { (ordinal: n, cost: $0.cost, offsetMs: $0.offsetMs, breakawayMs: $0.breakawayMs) }
        }
        var next: [Key: Node] = [:]
        func relax(_ key: Key, _ node: Node) {
            if let cur = next[key], cur.cost <= node.cost { return }
            next[key] = node
        }
        for (key, node) in states {
            var extra = node
            extra.cost += p.extraPenalty
            extra.matchedNewest = false
            relax(key, extra)
            for c in cands where c.ordinal > key.last {
                let skipped = key.last == start ? (trimLeadingMisses ? 0 : c.ordinal - first) : c.ordinal - key.last - 1
                var matched = node
                matched.cost += c.cost + Double(skipped) * p.missPenalty
                matched.lastOffsetMs = c.offsetMs
                matched.count += 1
                matched.sumMs += c.offsetMs
                if !recordsTrace {
                    matched.recent.removeAll { $0.ordinal <= c.ordinal - Self.recentNotes }
                    matched.recent.append((c.ordinal, c.offsetMs))
                }
                matched.matchedNewest = true

                // A breakaway: scored, but the line stays put.
                let fromLine = node.lineMs.map { abs(c.offsetMs - $0) } ?? .infinity
                if min(abs(c.offsetMs), fromLine) <= c.breakawayMs {
                    var breakaway = matched
                    breakaway.cost += p.breakawayCost
                    relax(Key(last: c.ordinal, line: key.line), breakaway)
                }
                // On the line, which moves to this hit.
                if let line = key.line {
                    let z = fromLine / (p.smoothnessSigmaMs * Double(c.ordinal - line).squareRoot())
                    matched.cost += z * z
                }
                matched.lineMs = c.offsetMs
                relax(Key(last: c.ordinal, line: c.ordinal), matched)
            }
        }
        var kept = next.map { (key: $0.key, node: $0.value) }
        if kept.count > p.maxStates {
            // Notes that went by since a path's last match will cost it too. Without
            // them, paths that stopped at a pause look cheapest and crowd out
            // every path where the player came back.
            let now = geometry.timeline.nearestOrdinal(to: hitTime)
            func outlook(_ s: (key: Key, node: Node)) -> Double {
                if s.key.last == start && trimLeadingMisses { return s.node.cost }
                return s.node.cost + Double(max(0, now - s.key.last)) * p.missPenalty
            }
            kept.sort { a, b in
                let (x, y) = (outlook(a), outlook(b))
                return x != y ? x < y : a.key < b.key
            }
            kept.removeLast(kept.count - p.maxStates)
        }
        kept.sort { $0.key < $1.key }
        if recordsTrace {
            for i in kept.indices {
                let node = kept[i].node
                arena.append(Step(hit: index, ordinal: node.matchedNewest ? kept[i].key.last : nil,
                                  offsetMs: node.matchedNewest ? node.lastOffsetMs ?? 0 : 0, parent: node.trace))
                kept[i].node.trace = arena.count - 1
            }
        }
        states = kept
    }

    /// The cheapest path, counting notes after its last match up to `lastOrdinal` as misses.
    func best(lastOrdinal: Int) -> (ordinal: Int, node: Node, trace: Int) {
        func total(_ s: (key: Key, node: Node)) -> Double {
            s.node.cost + Double(max(0, lastOrdinal - s.key.last)) * geometry.parameters.missPenalty
        }
        // `states` is in key order and `min` keeps the first of equals, so ties are stable.
        let b = states.min { total($0) < total($1) }!
        return (b.key.last, b.node, b.node.trace)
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

    /// Emission cost, offset and breakaway limit for matching a hit to note `n`, or nil if gated out.
    func emission(hitTime: Double, ordinal n: Int) -> (cost: Double, offsetMs: Double, breakawayMs: Double)? {
        let off = hitTime - timeline.time(ofOrdinal: n)
        let g = timeline.gap(around: n)
        let gap = off < 0 ? g.prev : g.next
        let frac = off / gap
        let sparse = isSparse(n)
        let gate = sparse ? parameters.sparseGate : parameters.supportedGate
        guard abs(frac) <= gate + 1e-9 else { return nil }
        let z = frac / (sparse ? parameters.sparseSigma : parameters.supportedSigma)
        return (z * z, timeline.grid.ms(samples: off),
                min(parameters.breakawayMaxMs, parameters.breakawayGapFraction * timeline.grid.ms(samples: gap)))
    }
}
